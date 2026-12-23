import DroppyKit
//
//  ThunderstormSnippetExpansion.swift
//  Droppy
//
//  Keyword expansion: type a snippet's keyword in any app and it becomes the
//  snippet. It reads every keystroke, so it is off until the user turns it
//  on (Settings, Thunderstorm, Snippets), and only then does macOS ask for
//  Input Monitoring.
//
//  A listen-only event tap: it never holds up or eats a keystroke, it only
//  reacts once a keyword is complete. Nothing typed is kept beyond the last
//  few characters a keyword needs, and nothing is read while a password
//  field has secure input on. What it watches for:
//
//  - Keywords match without regard to case; when two end the same typing,
//    the longer one wins.
//  - What it remembers starts over on an app switch, secure input, the
//    arrow and navigation keys, any ⌘ or ⌃ chord, a click, and after 15
//    seconds without typing.
//  - Typing on before a keyword is replaced cancels the replacement. Every
//    such decision is made before the keyword is deleted: once it is, the
//    snippet always follows, so typing can never leave the keyword gone and
//    nothing in its place. The snippet is made ready first
//    (`ThunderstormTextInsertion.prepare`), so the deletions and the
//    snippet go out back to back, with no gap for a keystroke to land in.
//  - Right before replacing, it reads the text behind the caret (when the
//    app says what it is). An app may not have taken the last keystroke in
//    yet (Chromium and Electron fields update their accessibility text a
//    beat late), so a keyword not there yet is read again for a moment
//    before everything is left as it was.
//  - When macOS switches the tap off (a slow callback, user input), it is
//    switched back on while Input Monitoring still holds; otherwise the
//    Snippets page shows the permission row.
//  - A short one-line result is typed; anything longer is pasted through
//    the clipboard, which gets its contents back afterwards.
//  - Never in Droppy's own fields (the launcher's search, Settings), always
//    in Droppy's notes editor.
//  - Optionally only once a space, Return or punctuation follows the
//    keyword, and optionally matching the keyword's capitals.
//

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Combine
import Foundation

@MainActor
final class ThunderstormSnippetExpander: ObservableObject {
    static let shared = ThunderstormSnippetExpander()

    enum Status {
        /// Switched off.
        case off
        /// Switched on, but macOS has not granted Input Monitoring.
        case needsPermission
        /// Watching for keywords.
        case active
    }

    /// macOS refused the keyboard tap, because Droppy has no Input
    /// Monitoring. The Snippets page shows a permission row from it, and a
    /// later reload tries again.
    @Published private(set) var isTapUnavailable = false

    /// Keywords, the buffer and its rules, read by the tap thread.
    private let state = ExpanderState()
    /// The running tap thread's own stop token, nil while no tap runs. Each
    /// thread gets a fresh one (see `ExpanderTapToken`).
    private var currentTap: ExpanderTapToken?
    private var appSwitchObserver: NSObjectProtocol?

    var status: Status {
        guard ThunderstormSnippetStore.shared.isExpansionEnabled else { return .off }
        if isTapUnavailable || !CGPreflightListenEventAccess() { return .needsPermission }
        return .active
    }

    func reload() {
        let store = ThunderstormSnippetStore.shared
        // Nothing is watched while Thunderstorm is off. Saving a snippet or
        // flipping the switch on its page reloads, and must not start the
        // tap for a droplet that is turned off.
        var keywords: [ExpanderState.Keyword] = []
        if ThunderstormWindowController.isOn && store.isExpansionEnabled {
            var seen = Set<String>()
            for snippet in store.snippets where snippet.isEnabled && snippet.keyword.count >= 2 {
                guard seen.insert(snippet.normalizedKeyword).inserted else { continue }
                keywords.append(ExpanderState.Keyword(text: snippet.normalizedKeyword, snippetID: snippet.id))
            }
        }
        state.update(keywords: keywords, afterDelimiter: store.expandsAfterDelimiter)
        if keywords.isEmpty {
            stop()
        } else {
            start()
        }
        objectWillChange.send()
    }

    /// Stops the tap whatever the flags say, for the off paths
    /// (`ThunderstormWindowController.stopEverything`).
    func stopAll() {
        state.update(keywords: [], afterDelimiter: false)
        stop()
    }

    /// Tries the tap again after it was refused, for when Input Monitoring
    /// may have been granted since (the Snippets page asks on every return
    /// to the app). A no-op while the tap runs or was never refused.
    func retryIfRefused() {
        guard isTapUnavailable, currentTap == nil else { return }
        reload()
    }

    /// The permission row's button: macOS's own prompt while the choice is
    /// still open, the Input Monitoring pane once it was answered.
    func requestKeyboardAccess() {
        let permissions = PermissionManager.shared
        if permissions.isInputMonitoringUndetermined {
            if permissions.requestInputMonitoring() {
                retryIfRefused()
            }
        } else {
            permissions.openInputMonitoringSettings()
        }
    }

    private func start() {
        guard currentTap == nil else { return }
        let state = self.state
        let token = ExpanderTapToken()
        let thread = Thread {
            let created = ExpanderTap.run(state: state, token: token) {
                Task { @MainActor in
                    ThunderstormSnippetExpander.shared.tapDidStart(token)
                }
            }
            guard !created else { return }
            Task { @MainActor in
                ThunderstormSnippetExpander.shared.tapWasRefused(token)
            }
        }
        thread.name = "Thunderstorm snippet expansion"
        thread.qualityOfService = .userInteractive
        currentTap = token
        thread.start()
        if appSwitchObserver == nil {
            // Typing in one app and finishing a keyword in another is not a
            // keyword.
            appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [state] _ in
                state.reset()
            }
        }
    }

    private func stop() {
        currentTap?.stop()
        currentTap = nil
        if isTapUnavailable {
            isTapUnavailable = false
        }
        if let appSwitchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appSwitchObserver)
            self.appSwitchObserver = nil
        }
    }

    private func tapDidStart(_ token: ExpanderTapToken) {
        guard currentTap === token, isTapUnavailable else { return }
        isTapUnavailable = false
    }

    /// The thread exits at once when `tapCreate` fails. Without letting go
    /// of its token every later reload found a tap "running" and returned,
    /// so the switch read on and did nothing until it was flipped off and
    /// on again. Only the failed thread's own token is dropped: a newer
    /// thread started in between is left alone.
    private func tapWasRefused(_ token: ExpanderTapToken) {
        guard currentTap === token else { return }
        currentTap = nil
        isTapUnavailable = true
    }

    /// macOS switched a running tap off and Input Monitoring is gone, so it
    /// cannot go back on: reported as a refusal, so the Snippets page shows
    /// the permission row and a later grant starts a fresh tap.
    fileprivate func tapWasDisabledForGood(_ token: ExpanderTapToken) {
        tapWasRefused(token)
    }

    // MARK: Replacing a keyword

    /// Where the keyword was typed, to go back to after a question.
    private struct Target: Sendable {
        /// The app in front, when the keyword went to another app.
        let processIdentifier: pid_t?
        /// Droppy's own window (its notes editor), when it went there.
        let windowNumber: Int?

        @MainActor
        var window: NSWindow? {
            windowNumber.flatMap { NSApp.window(withWindowNumber: $0) }
        }

        @MainActor
        var ownsKeyboard: Bool {
            if windowNumber != nil {
                guard let window, NSApp.keyWindow === window else { return false }
                return window.firstResponder is MarkdownEditorTextViewBase
            }
            guard NSApp.keyWindow == nil, let processIdentifier else { return false }
            return NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier
        }

        @MainActor
        func bringBack() {
            if let window {
                // A notes panel takes the keyboard without activating
                // Droppy, as it does when clicked.
                window.makeKey()
            } else if let processIdentifier {
                NSRunningApplication(processIdentifier: processIdentifier)?.activate()
            }
        }
    }

    fileprivate static func expand(_ match: ExpanderMatch) {
        let store = ThunderstormSnippetStore.shared
        guard ThunderstormWindowController.isOn, store.isExpansionEnabled,
              let snippet = store.snippet(id: match.snippetID), snippet.isEnabled else { return }
        // Typing went on after the keyword: leave it all as it is.
        guard shared.state.currentGeneration() == match.generation else { return }

        // In Droppy itself only the notes editor expands; never the
        // launcher's search, Settings or any other field of Droppy's.
        let ownWindow = NSApp.keyWindow
        if let ownWindow, !(ownWindow.firstResponder is MarkdownEditorTextViewBase) { return }
        let target = Target(
            processIdentifier: ownWindow == nil ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil,
            windowNumber: ownWindow?.windowNumber
        )

        let arguments = store.arguments(of: snippet)
        let proceed: @MainActor (Bool) -> Void = { prompted in
            if arguments.contains(where: { $0.defaultValue == nil }) {
                Self.askForArguments(snippet, arguments: arguments, match: match, target: target)
            } else {
                Self.replace(match, with: snippet, arguments: [:], target: target,
                             expectedGeneration: prompted ? nil : match.generation)
            }
        }
        guard snippet.confirmsBeforeInserting else {
            proceed(false)
            return
        }
        Task { @MainActor in
            let rendering = ThunderstormSnippetStore.render(snippet)
            let insert = await DroppyNativeAlert.confirm(
                title: String(localized: "Insert “\(snippet.name)”?"),
                message: String(rendering.text.prefix(240)),
                actionButtonTitle: String(localized: "Insert"),
                style: .informational,
                symbol: "text.quote"
            )
            guard insert else { return }
            target.bringBack()
            do { try await Task.sleep(nanoseconds: 200_000_000) }
            catch { return }
            proceed(true)
        }
    }

    /// The snippet asks for values: the launcher opens on its own with its
    /// argument bar, and the keyword is replaced once they are in. Leaving
    /// the bar leaves the keyword where it was.
    private static func askForArguments(
        _ snippet: ThunderstormSnippet,
        arguments: [ThunderstormPlaceholderArgument],
        match: ExpanderMatch,
        target: Target
    ) {
        let request = ThunderstormArgumentRequest(
            commandID: snippet.commandID,
            title: snippet.name,
            symbolName: "text.quote",
            arguments: ThunderstormPlaceholders.argumentFields(arguments),
            actionTitle: String(localized: "Insert")
        ) { values in
            let filled = ThunderstormPlaceholders.argumentValues(from: values, for: arguments)
            if target.windowNumber != nil {
                target.bringBack()
                Task { @MainActor in
                    do { try await Task.sleep(nanoseconds: 150_000_000) }
                    catch { return }
                    ThunderstormSnippetExpander.replace(match, with: snippet, arguments: filled, target: target)
                }
            } else {
                ThunderstormSnippetExpander.replace(match, with: snippet, arguments: filled, target: target)
            }
        }
        ThunderstormWindowController.shared.presentArguments(request, standalone: true)
    }

    private static func replace(
        _ match: ExpanderMatch,
        with snippet: ThunderstormSnippet,
        arguments: [String: String],
        target: Target,
        expectedGeneration: UInt64? = nil
    ) {
        guard canInsert(snippet, into: target) else { return }
        // Prompt typing and reactivation have their own generations. Once
        // back at the keyword, only subsequent user input cancels the edit.
        let generation = shared.state.currentGeneration()
        if let expectedGeneration, generation != expectedGeneration { return }

        let rendering = ThunderstormSnippetStore.render(snippet, arguments: arguments)
        var text = rendering.text
        if ThunderstormSnippetStore.shared.matchesKeywordCase {
            text = matchingCase(text, typed: match.typedKeyword, keyword: snippet.keyword)
        }
        var cursorOffset = rendering.cursorOffsetFromEnd
        if !match.delimiter.isEmpty {
            text += match.delimiter
            if cursorOffset > 0 { cursorOffset += match.delimiter.count }
        }
        let inserted = text
        let caretOffset = cursorOffset
        let isMarkdown = snippet.format == .markdown

        Task { @MainActor in
            guard await keywordIsInPlace(match, target: target, generation: generation) else { return }
            // What can take a moment is done first: rendering Markdown as
            // rich text runs WebKit, and reading the clipboard to give it
            // back can wait on the app that copied. Nothing is posted yet.
            let prepared = ThunderstormTextInsertion.prepare(inserted, cursorOffsetFromEnd: caretOffset, markdown: isMarkdown)
            // Every reason to stop is checked here, after that and before
            // anything is deleted. Past this line nothing cancels and nothing
            // waits: the deletions and the snippet are posted back to back in
            // this same turn, and posted events reach the app in order (the
            // paste sets the pasteboard before its ⌘V), so no keystroke of
            // the user's can land between them. Stopping after the delete is
            // what used to lose the keyword.
            guard shared.state.currentGeneration() == generation,
                  canInsert(snippet, into: target) else { return }
            ThunderstormTextInsertion.deleteBackward(match.deleteCount)
            ThunderstormTextInsertion.post(prepared)
        }
    }

    private static func canInsert(_ snippet: ThunderstormSnippet, into target: Target) -> Bool {
        let store = ThunderstormSnippetStore.shared
        return ThunderstormWindowController.isOn && store.isExpansionEnabled
            && snippet.isEnabled && store.snippet(id: snippet.id) == snippet
            && !IsSecureEventInputEnabled() && target.ownsKeyboard
    }

    /// How long an app gets to take in the keystroke that completed the
    /// keyword, and how often it is asked again meanwhile. External reads
    /// run on their own queue, so a busy app never holds up Droppy's UI.
    private static let keywordWait: Duration = .milliseconds(100)
    private static let keywordRetry: Duration = .milliseconds(15)

    /// Whether the keyword (and its delimiter) sits right behind the caret,
    /// asked again for a moment while the app has not taken the last
    /// keystroke in yet. False when the user types or clicks meanwhile, when
    /// the text plainly says something else, or when it never arrives. The
    /// keyword minus its last character is never taken as there: if that
    /// keystroke never lands, deleting would remove the wrong characters.
    private static func keywordIsInPlace(_ match: ExpanderMatch, target: Target, generation: UInt64) async -> Bool {
        let deadline = ContinuousClock.now + keywordWait
        while true {
            guard shared.state.currentGeneration() == generation else { return false }
            let check = await keywordCheck(match, target: target, generation: generation)
            // The external read yields while its app answers. A key, click,
            // focus change or secure-input field meanwhile cancels the edit.
            guard !Task.isCancelled, shared.state.currentGeneration() == generation,
                  target.ownsKeyboard, !IsSecureEventInputEnabled() else { return false }
            switch check {
            case .present:
                return true
            case .unknown:
                // A Return may already have sent the line (a chat): never
                // delete across one that cannot be checked.
                return !match.delimiter.contains(where: \.isNewline)
            case .gone:
                return false
            case .pending:
                guard ContinuousClock.now < deadline else { return false }
                do { try await Task.sleep(for: keywordRetry) } catch { return false }
            }
        }
    }

    private enum KeywordCheck {
        /// Right behind the caret.
        case present
        /// Not yet: the text ends partway into it, as when the app has not
        /// taken the last keystroke in.
        case pending
        /// The text behind the caret says something else.
        case gone
        /// The app does not say.
        case unknown
    }

    private static func keywordCheck(_ match: ExpanderMatch, target: Target, generation: UInt64) async -> KeywordCheck {
        guard target.ownsKeyboard else { return .gone }
        let expected = (match.typedKeyword + match.delimiter).lowercased()
        let before: String
        if target.windowNumber != nil {
            guard let window = target.window else { return .gone }
            guard let textView = window.firstResponder as? NSTextView else { return .unknown }
            let selection = textView.selectedRange()
            guard selection.length == 0 else { return .gone }
            let string = textView.string as NSString
            let length = min((expected as NSString).length, selection.location)
            guard selection.location <= string.length else { return .gone }
            before = string.substring(with: NSRange(location: selection.location - length, length: length))
        } else {
            guard let pid = target.processIdentifier,
                  let read = await externalTextBeforeCaret(
                    pid: pid,
                    length: (expected as NSString).length,
                    timeout: ThunderstormAccessibility.timeout,
                    state: shared.state,
                    generation: generation
                  ) else {
                return .unknown
            }
            before = read
        }
        let lowered = before.lowercased()
        if lowered.hasSuffix(expected) { return .present }
        // Partway in: the text ends with the start of the keyword, or with
        // nothing at all yet.
        if lowered.isEmpty { return .pending }
        var prefix = expected
        while !prefix.isEmpty {
            prefix.removeLast()
            if !prefix.isEmpty, lowered.hasSuffix(prefix) { return .pending }
        }
        return .gone
    }

    /// AX is synchronous IPC. Keep it off both the main actor and Swift's
    /// cooperative pool, and ask the captured app rather than whichever app
    /// happens to be in front by the time the queued read starts.
    private nonisolated static let caretReadQueue = DispatchQueue(
        label: "app.droppy.thunderstorm.snippet-caret",
        qos: .userInitiated
    )

    private nonisolated static func externalTextBeforeCaret(
        pid: pid_t,
        length: Int,
        timeout: Float,
        state: ExpanderState,
        generation: UInt64
    ) async -> String? {
        guard !Task.isCancelled else { return nil }
        return await withOneShotContinuation { continuation in
            caretReadQueue.async {
                // A busy app can leave older reads queued. Skip them before
                // another AX timeout delays the keyword still being typed.
                guard state.currentGeneration() == generation else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: readExternalTextBeforeCaret(pid: pid, length: length, timeout: timeout))
            }
        }
    }

    private nonisolated static func readExternalTextBeforeCaret(pid: pid_t, length: Int, timeout: Float) -> String? {
        guard pid > 0, length > 0 else { return nil }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, timeout)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &selection),
              selection.location >= 0, selection.length == 0 else { return nil }
        let caret = selection.location
        let span = min(caret, length * 2)
        guard span > 0 else { return "" }
        var wanted = CFRange(location: caret - span, length: span)
        if let wantedValue = AXValueCreate(.cfRange, &wanted) {
            var piece: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                wantedValue,
                &piece
            ) == .success, let text = piece as? String {
                return text
            }
        }
        var whole: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &whole) == .success,
              let text = whole as? String else { return nil }
        let utf16 = text.utf16
        guard caret <= utf16.count else { return nil }
        let end = utf16.index(utf16.startIndex, offsetBy: caret)
        let start = utf16.index(end, offsetBy: -span)
        return String(utf16[start..<end])
    }

    /// The snippet with its first letter capitalised when the keyword was
    /// typed with a capital its own spelling does not have.
    static func matchingCase(_ text: String, typed: String, keyword: String) -> String {
        guard let typedLetter = typed.first(where: \.isLetter), typedLetter.isUppercase,
              let ownLetter = keyword.first(where: \.isLetter), !ownLetter.isUppercase,
              let index = text.firstIndex(where: \.isLetter) else { return text }
        var result = text
        result.replaceSubrange(index...index, with: String(text[index]).uppercased())
        return result
    }
}

// MARK: - The tap thread

/// A completed keyword, as the tap thread saw it.
struct ExpanderMatch: Sendable {
    let snippetID: UUID
    /// The keyword as it was typed, capitals included.
    let typedKeyword: String
    /// What ended it when expansion waits for one (a space, a Return, a
    /// full stop), else empty. It is typed again after the snippet.
    let delimiter: String
    /// The keystroke count when it completed; a later one cancels it.
    let generation: UInt64

    var deleteCount: Int { typedKeyword.count + delimiter.count }
}

/// One tap thread's stop switch and its run loop. Every thread owns a fresh
/// one, so a stop can never be undone by the reload that starts the next
/// thread. With one shared flag that `update(keywords:)` cleared, a reload
/// inside the old thread's run-loop slice took the stop back and started a
/// second tap beside it, both feeding one buffer, and no keyword matched
/// again until relaunch.
final class ExpanderTapToken: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    private var runLoop: CFRunLoop?

    var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    /// The tap thread hands over its run loop, so a stop ends the wait at
    /// once instead of up to a slice later. False when the stop came first.
    func attach(_ loop: CFRunLoop) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !stopped else { return false }
        runLoop = loop
        return true
    }

    func stop() {
        lock.lock()
        stopped = true
        let loop = runLoop
        runLoop = nil
        lock.unlock()
        if let loop {
            CFRunLoopStop(loop)
        }
    }
}

/// What the tap thread and the main thread share, behind a lock.
final class ExpanderState: @unchecked Sendable {
    struct Keyword: Sendable {
        /// Lowercased.
        let text: String
        let snippetID: UUID
    }

    /// What may end a keyword when expansion waits for one.
    static let delimiters: Set<Character> = [" ", "\n", ".", ",", "!", "?", ";", ":", ")", "]", "\u{00A0}"]
    /// Seconds without typing after which the buffer starts over.
    static let idleReset: CFAbsoluteTime = 15

    private let lock = NSLock()
    /// Longest first, so the longer of two keywords that end the same
    /// typing wins.
    private var keywords: [Keyword] = []
    private var longest = 0
    private var afterDelimiter = false
    private var buffer = ""
    private var lastKeyAt: CFAbsoluteTime = 0
    private var generation: UInt64 = 0

    func update(keywords: [Keyword], afterDelimiter: Bool) {
        lock.lock(); defer { lock.unlock() }
        self.keywords = keywords.sorted { $0.text.count > $1.text.count }
        longest = keywords.map(\.text.count).max() ?? 0
        self.afterDelimiter = afterDelimiter
        buffer = ""
        generation &+= 1
    }

    func reset() {
        lock.lock(); buffer = ""; generation &+= 1; lock.unlock()
    }

    func deleteLast() {
        lock.lock(); if !buffer.isEmpty { buffer.removeLast() }; lock.unlock()
    }

    func currentGeneration() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        return generation
    }

    /// A real keystroke arrived (any key): counts it, and starts over after
    /// a long pause.
    func noteKeystroke() {
        lock.lock(); defer { lock.unlock() }
        generation &+= 1
        let now = CFAbsoluteTimeGetCurrent()
        if now - lastKeyAt > Self.idleReset { buffer = "" }
        lastKeyAt = now
    }

    var waitsForDelimiter: Bool {
        lock.lock(); defer { lock.unlock() }
        return afterDelimiter
    }

    /// Appends typed characters and returns the keyword they complete, if
    /// any.
    func append(_ typed: String) -> ExpanderMatch? {
        lock.lock(); defer { lock.unlock() }
        guard longest > 0 else { return nil }

        if afterDelimiter, typed.count == 1, let character = typed.first, Self.delimiters.contains(character) {
            let candidate = buffer
            buffer = ""
            guard let keyword = matchingKeyword(endOf: candidate, requireBoundary: true) else {
                buffer = typed
                return nil
            }
            return ExpanderMatch(
                snippetID: keyword.snippetID,
                typedKeyword: String(candidate.suffix(keyword.text.count)),
                delimiter: typed,
                generation: generation
            )
        }

        buffer += typed
        if buffer.count > longest + 1 { buffer = String(buffer.suffix(longest + 1)) }
        guard !afterDelimiter, let keyword = matchingKeyword(endOf: buffer, requireBoundary: false) else { return nil }
        let typedKeyword = String(buffer.suffix(keyword.text.count))
        buffer = ""
        return ExpanderMatch(snippetID: keyword.snippetID, typedKeyword: typedKeyword, delimiter: "", generation: generation)
    }

    /// The longest keyword `text` ends with. With `requireBoundary`, a
    /// keyword that starts with a letter or digit must start a word: "addr"
    /// does not fire inside "myaddr".
    private func matchingKeyword(endOf text: String, requireBoundary: Bool) -> Keyword? {
        let lowered = text.lowercased()
        for keyword in keywords where lowered.hasSuffix(keyword.text) {
            guard requireBoundary,
                  let first = keyword.text.first, first.isLetter || first.isNumber,
                  text.count > keyword.text.count else { return keyword }
            let before = text[text.index(text.endIndex, offsetBy: -(keyword.text.count + 1))]
            if before.isLetter || before.isNumber { continue }
            return keyword
        }
        return nil
    }
}

/// What the tap's callback reaches: the shared state, the thread's stop
/// token, and the tap itself once it exists, so a tap macOS switched off can
/// be switched back on. Created before the tap (its pointer is the tap's
/// user info) and filled in right after; only the tap thread touches `port`,
/// and no callback runs before the run loop does.
private final class ExpanderTapContext: @unchecked Sendable {
    let state: ExpanderState
    let token: ExpanderTapToken
    var port: CFMachPort?

    init(state: ExpanderState, token: ExpanderTapToken) {
        self.state = state
        self.token = token
    }
}

private enum ExpanderTap {
    /// Runs the tap until `token` is stopped, calling `onRunning` once it is
    /// listening. Returns false at once when macOS refuses the tap, which is
    /// what a missing Input Monitoring grant looks like from here.
    static func run(state: ExpanderState, token: ExpanderTapToken, onRunning: () -> Void) -> Bool {
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
        let box = ExpanderTapContext(state: state, token: token)
        let context = Unmanaged.passRetained(box).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .tailAppendEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let box = Unmanaged<ExpanderTapContext>.fromOpaque(context).takeUnretainedValue()
                ExpanderTap.handle(type: type, event: event, context: box)
                return Unmanaged.passUnretained(event)
            },
            userInfo: context
        ) else {
            Unmanaged<ExpanderTapContext>.fromOpaque(context).release()
            return false
        }
        box.port = tap
        let loop: CFRunLoop = CFRunLoopGetCurrent()
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        if token.attach(loop) {
            onRunning()
            while !token.isStopped {
                _ = CFRunLoopRunInMode(.defaultMode, 0.5, false)
            }
        }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(loop, source, .commonModes)
        CFMachPortInvalidate(tap)
        box.port = nil
        Unmanaged<ExpanderTapContext>.fromOpaque(context).release()
        return true
    }

    /// macOS switched the tap off: after a callback that ran long, or for
    /// user input. While Input Monitoring holds it goes straight back on;
    /// without the grant the thread stops and the Snippets page shows the
    /// permission row, instead of reading Active while nothing expands.
    private static func tapWasDisabled(_ context: ExpanderTapContext) {
        context.state.reset()
        if CGPreflightListenEventAccess(), let port = context.port {
            CGEvent.tapEnable(tap: port, enable: true)
            return
        }
        let token = context.token
        token.stop()
        Task { @MainActor in
            ThunderstormSnippetExpander.shared.tapWasDisabledForGood(token)
        }
    }

    static func handle(type: CGEventType, event: CGEvent, context: ExpanderTapContext) {
        let state = context.state
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            tapWasDisabled(context)
            return
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            // A click may move the caret anywhere.
            state.noteKeystroke()
            state.reset()
            return
        case .keyDown:
            break
        default:
            return
        }
        // Our own synthetic keystrokes, and anything typed into a password field.
        if event.getIntegerValueField(.eventSourceUserData) == ThunderstormTextInsertion.syntheticEventMarker { return }
        state.noteKeystroke()
        if IsSecureEventInputEnabled() { state.reset(); return }

        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            state.reset()
            return
        }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        switch keyCode {
        case 51: // delete
            state.deleteLast()
            return
        case 36, 76: // return, enter
            if state.waitsForDelimiter, let match = state.append("\n") {
                deliver(match)
            } else {
                state.reset()
            }
            return
        case 48, 53, 117, 115, 119, 116, 121, 123, 124, 125, 126:
            // tab, escape, forward delete, home, end, page up and down, arrows
            state.reset()
            return
        default:
            break
        }
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &length, unicodeString: &characters)
        guard length > 0 else { return }
        let typed = String(utf16CodeUnits: characters, count: length)
        guard let match = state.append(typed) else { return }
        deliver(match)
    }

    private static func deliver(_ match: ExpanderMatch) {
        Task { @MainActor in
            ThunderstormSnippetExpander.expand(match)
        }
    }
}
