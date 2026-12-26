import DroppyKit
//
//  ThunderstormExtensionSession.swift
//  Droppy
//
//  One extension command running: its Node process, the screen it draws,
//  the highlight, the search text, a form's values, and every request the
//  command makes of Droppy (the clipboard, opening things, questions, the
//  selected text, a sign-in, launching another command, asking AI).
//
//  Most sessions run inside the launcher (`ThunderstormSearchModel` owns one
//  at a time and draws `ThunderstormExtensionSurface` for it). Two run
//  without it:
//
//  - `.detached`: a no-view command run in the background, on its interval
//    or by another command. It never toasts, asks or opens anything.
//  - `.menuBar`: a menu bar command, drawing into its Command Center tile
//    (`ThunderstormExtensionMenuBar`). Pressed, it may show a HUD, copy,
//    open and ask; refreshed on its interval, it is as quiet as `.detached`.
//

import AppKit
import ApplicationServices
import Combine
import Darwin
import Foundation
import OSLog

@MainActor
final class ThunderstormExtensionSession: ObservableObject, Identifiable {
    struct Toast: Equatable {
        struct Action: Equatable {
            let title: String
            let handler: String?
            let shortcut: ThunderstormJSON?
        }

        let id: String
        let style: String
        let title: String
        let message: String?
        let primary: Action?
        let secondary: Action?

        init(id: String, style: String, title: String, message: String? = nil, primary: Action? = nil, secondary: Action? = nil) {
            self.id = id
            self.style = style
            self.title = title
            self.message = message
            self.primary = primary
            self.secondary = secondary
        }
    }

    enum Ending {
        /// Close the launcher (a copy, an open, `closeMainWindow`).
        case closeWindow
        /// Back to Thunderstorm's own search (`popToRoot`, Escape on the
        /// command's first screen).
        case popToRoot
    }

    enum Presentation: Equatable {
        /// Inside the launcher.
        case launcher
        /// No window: a no-view command run in the background.
        case detached
        /// A menu bar command, drawing into its status item.
        case menuBar
    }

    let id = UUID()
    let installedExtension: ThunderstormInstalledExtension
    let command: ThunderstormExtensionManifest.Command
    let presentation: Presentation
    /// What the command was launched with.
    private(set) var options = ThunderstormExtensionLaunchOptions()

    /// The screen on top of the command's navigation stack.
    @Published private(set) var screen: ThunderstormExtensionNode?
    @Published private(set) var depth = 1
    @Published private(set) var selectedItemID: String?
    @Published private(set) var searchText = ""
    @Published private(set) var toast: Toast?
    @Published private(set) var failure: String?
    @Published private(set) var isStarting = true
    @Published var formValues: [String: ThunderstormJSON] = [:]
    /// Bumped by a keyboard step, so the list scrolls to follow the keys and
    /// never on a render or a hover.
    @Published private(set) var navigationTick = 0
    /// Bumped only when what the launcher draws around the command changes
    /// (the kind of screen, its search prompt and dropdown, the footer's
    /// actions), so the launcher redraws its header and footer then and not
    /// on every render (a speed test renders ten times a second).
    @Published private(set) var chromeRevision = 0
    /// The search bar dropdown's value (`List.Dropdown`).
    @Published private(set) var dropdownValue: String?
    /// The form field holding the keyboard, by id. Moving it tells the
    /// fields, as their `onBlur` and `onFocus` expect.
    @Published var focusedFormFieldID: String? {
        didSet {
            guard focusedFormFieldID != oldValue else { return }
            if let oldValue { sendFormFocusEvent("blur", to: oldValue, handler: "onBlur") }
            if let focusedFormFieldID { sendFormFocusEvent("focus", to: focusedFormFieldID, handler: "onFocus") }
        }
    }
    /// A detail page scroll the keys asked for.
    @Published private(set) var detailScroll = DetailScroll(tick: 0, delta: 0)
    /// The submenu the ⌘K menu shows (`ActionPanel.Submenu`), by node id;
    /// nil shows the panel's first level.
    @Published private(set) var openSubmenuID: String?

    struct DetailScroll: Equatable {
        let tick: Int
        /// Points to move; positive scrolls down.
        let delta: CGFloat
    }
    private var chromeSignature = ""

    /// What the launcher should do when the command lets go of it.
    var onEnd: ((Ending) -> Void)?
    /// A new search text the command set itself (`clearSearchBar`, a
    /// controlled search bar).
    var onSearchTextReset: (() -> Void)?
    /// A menu bar command's tree, as it renders.
    var onRender: ((ThunderstormJSON) -> Void)?
    /// Anything the command said or asked, for owners that keep it alive
    /// while it is busy (the menu bar).
    var onActivity: (() -> Void)?
    /// The process ended; true when it ran without a fatal error.
    var onFinish: ((Bool) -> Void)?

    private var process: Process?
    private var stdinHandle: FileHandle?
    /// The command's two output streams.
    private enum CommandStream: Sendable { case output, errors }
    private enum ProcessEvent: Sendable {
        case data(CommandStream, Data)
        case streamEnded(CommandStream, String?)
        case exited(Int32)
    }
    /// Each reader closes its descriptor only after its serial read handler.
    private var openReadEnds: [CommandStream: ThunderstormExtensionOutputReader] = [:]
    private var exitStatus: Int32?
    private var processEvents: AsyncStream<ProcessEvent>.Continuation?
    private var processEventTask: Task<Void, Never>?
    private var drainDeadline: Task<Void, Never>?
    private var storageTasks: [Int: Task<Void, Never>] = [:]
    /// A no-view command said it is done.
    private var isFinished = false
    private var isRetired = false
    private var isShuttingDown = false
    private var hadFatalError = false
    private var didReportFinish = false
    /// Commands whose launcher screen is gone but whose process still has
    /// work to finish (a no-view command that closed the window first, then
    /// copies), kept alive until their process ends.
    private static var retiring: [ObjectIdentifier: ThunderstormExtensionSession] = [:]
    /// Commands waiting for a sign-in in the browser. The launcher steps
    /// aside for the browser; the command keeps running and comes back.
    private static var signingIn: [ObjectIdentifier: ThunderstormExtensionSession] = [:]
    /// Waiting for a sign-in in the browser: the menu bar leaves it running
    /// rather than unloading it as settled.
    private(set) var isAwaitingSignIn = false
    /// Its owner let go of the command while it waited for a sign-in: the
    /// launcher takes it back afterwards, anything else stops it then.
    private var wasSetAsideForSignIn = false
    /// AI questions (`AI.ask`) not answered yet, by request id, from the
    /// request until its answer or `cancel`. One waiting for the extension's
    /// consent has no task yet.
    private var openAIQuestions = Set<Int>()
    private var aiTasks: [Int: Task<Void, Never>] = [:]
    private var outputBuffer = Data()
    private var stderrTail: [String] = []
    private var didEnd = false
    private var searchDebounce: Task<Void, Never>?
    private var toastDismissal: Task<Void, Never>?
    /// What was sent to the command as its search text lately, so a
    /// controlled search bar's echo of it is not taken for a new value.
    private var recentSearchTexts: [String] = []
    private let writeQueue = DispatchQueue(label: "app.getdroppy.thunderstorm.extension.stdin")
    private let log = Logger(subsystem: "app.getdroppy.Droppy", category: "thunderstorm-extensions")

    var title: String { command.title }
    var extensionTitle: String { installedExtension.title }
    var isNoView: Bool { (command.mode ?? "view") == "no-view" }
    /// Launched in the background: nothing it does may interrupt.
    var isBackground: Bool { options.launchType == .background }
    var isRunning: Bool { process != nil && !isShuttingDown }

    init(
        installedExtension: ThunderstormInstalledExtension,
        command: ThunderstormExtensionManifest.Command,
        presentation: Presentation = .launcher
    ) {
        self.installedExtension = installedExtension
        self.command = command
        self.presentation = presentation
    }

    // MARK: - Process

    func start(_ options: ThunderstormExtensionLaunchOptions = ThunderstormExtensionLaunchOptions()) {
        self.options = options
        let runtime = ThunderstormExtensionRuntime.shared
        guard runtime.isReady, let node = runtime.nodeURL else {
            fail(String(localized: "Extensions need their runtime. Install it in Settings, Vela, Extensions."))
            reportFinish(succeeded: false)
            return
        }
        let support = ThunderstormExtensionStore.supportDirectory.appendingPathComponent(installedExtension.id, isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = node
        process.arguments = runtime.nodeOptions + [ThunderstormExtensionRuntime.hostScriptURL.path]
        process.currentDirectoryURL = installedExtension.directory
        var environment = ProcessInfo.processInfo.environment
        environment["DROPPY_EXT_DIR"] = installedExtension.directory.path
        environment["DROPPY_EXT_COMMAND"] = command.name
        environment["DROPPY_EXT_NAME"] = installedExtension.manifest.name
        environment["DROPPY_EXT_SUPPORT"] = support.path
        environment["DROPPY_EXT_MODULES"] = ThunderstormExtensionRuntime.modulesDirectory.path
        environment["DROPPY_EXT_UTILS"] = ThunderstormExtensionRuntime.utilsScriptURL.path
        environment["NODE_ENV"] = installedExtension.isDevelopment ? "development" : "production"
        environment["NODE_NO_WARNINGS"] = "1"
        let searchPath = [node.deletingLastPathComponent().path, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        environment["PATH"] = (searchPath + [environment["PATH"] ?? ""]).joined(separator: ":")
        process.environment = environment

        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        let (events, continuation) = AsyncStream<ProcessEvent>.makeStream()
        processEvents = continuation
        processEventTask = Task { @MainActor [weak self] in
            for await event in events {
                guard let self else { return }
                switch event {
                case .data(.output, let data): self.receive(data)
                case .data(.errors, let data): self.receiveLog(String(decoding: data, as: UTF8.self))
                case .streamEnded(let stream, let error): self.streamReachedEnd(stream, error: error)
                case .exited(let status): self.processEnded(status: status)
                }
            }
        }
        process.terminationHandler = Self.processExitHandler(continuation)

        do {
            for (stream, handle) in [(CommandStream.output, output.fileHandleForReading), (.errors, errors.fileHandleForReading)] {
                openReadEnds[stream] = try ThunderstormExtensionOutputReader(
                    handle: handle,
                    onData: Self.processDataHandler(stream, continuation),
                    onEnd: Self.processStreamEndHandler(stream, continuation)
                )
            }
            try process.run()
        } catch {
            for reader in openReadEnds.values { reader.close() }
            openReadEnds.removeAll()
            continuation.finish()
            processEvents = nil
            processEventTask = nil
            fail(error.localizedDescription)
            reportFinish(succeeded: false)
            return
        }
        self.process = process
        stdinHandle = input.fileHandleForWriting
        for reader in openReadEnds.values { reader.start() }

        let preferences = ThunderstormExtensionPreferences.values(for: installedExtension, command: command)
        // A command drawn in the launcher picks its colours and icons for the
        // launcher's own appearance (its Dark or Light setting, or Dynamic
        // Glass chrome), not the system's; anything else follows the system.
        let isDark = presentation == .launcher
            ? ThunderstormWindowController.shared.launcherIsDark
            : NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        var launch: [String: Any] = [
            "t": "launch",
            "mode": command.mode ?? "view",
            "preferences": preferences.mapValues(\.foundationValue),
            "arguments": options.completeArguments(for: command),
            "appearance": isDark ? "dark" : "light",
            "launchType": options.launchType.rawValue,
            "owner": installedExtension.listing?.owner?.handle ?? installedExtension.listing?.author?.handle ?? "",
            "extensionName": installedExtension.manifest.name,
            "isDevelopment": installedExtension.isDevelopment,
            "ai": ThunderstormExtensionAI.hostState(for: installedExtension.id),
        ]
        if let context = options.launchContext, !context.isNull {
            launch["launchContext"] = context.foundationValue
        }
        if let text = options.fallbackText, !text.isEmpty {
            launch["fallbackText"] = text
        }
        send(launch)
        // Run by hand once, a command with an interval keeps running in the
        // background from then on.
        if presentation == .launcher, !isBackground {
            ThunderstormExtensionBackground.shared.noteUserRun(installedExtension, command)
        }
    }

    /// Takes the command off screen. Its process gets a moment to finish
    /// what it started (an open, a copy after `closeMainWindow`); a no-view
    /// command runs until it says it is done, for at most half a minute.
    /// A command waiting for a sign-in keeps running and comes back after it.
    func stop(immediately: Bool = false) {
        searchDebounce?.cancel()
        if immediately {
            wasSetAsideForSignIn = false
            Self.signingIn.removeValue(forKey: ObjectIdentifier(self))
            if process != nil { Self.retiring[ObjectIdentifier(self)] = self }
            shutDown()
            return
        }
        if isAwaitingSignIn {
            wasSetAsideForSignIn = true
            Self.signingIn[ObjectIdentifier(self)] = self
            return
        }
        guard process != nil, !isRetired else { return }
        isRetired = true
        Self.retiring[ObjectIdentifier(self)] = self
        let grace: TimeInterval = (isNoView && !isFinished) ? 30 : 1
        DispatchQueue.main.asyncAfter(deadline: .now() + grace) { [weak self] in
            self?.shutDownUnlessAnswering(waited: grace)
        }
    }

    /// A no-view command still waiting for an AI answer (it closed the
    /// window first, as most do, and a model on this Mac can be slow) keeps
    /// running for up to two minutes in all. A command on screen that the
    /// user left stops at once, and its questions with it.
    private func shutDownUnlessAnswering(waited: TimeInterval) {
        if isNoView, !isFinished, !openAIQuestions.isEmpty, waited < 120 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
                self?.shutDownUnlessAnswering(waited: waited + 10)
            }
            return
        }
        shutDown()
    }

    private func shutDown() {
        guard let process, !isShuttingDown else { return }
        isShuttingDown = true
        cancelAIQuestions()
        cancelStorageTasks()
        writeQueue.async { [stdinHandle] in try? stdinHandle?.close() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard self?.process === process, process.isRunning else { return }
            process.terminate()
            // A command can ignore SIGTERM or stop reading stdin. Re-check the
            // same Process before killing it so a stale deadline cannot hit a
            // later session or a recycled PID.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard self?.process === process, process.isRunning else { return }
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    private func send(_ message: [String: Any]) {
        guard process != nil, !isShuttingDown else { return }
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        let handle = stdinHandle
        writeQueue.async {
            try? handle?.write(contentsOf: data + Data([0x0A]))
        }
    }

    private func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        outputBuffer.append(data)
        while let newline = outputBuffer.firstIndex(of: 0x0A) {
            let line = outputBuffer[outputBuffer.startIndex..<newline]
            outputBuffer.removeSubrange(outputBuffer.startIndex...newline)
            guard !line.isEmpty,
                  let object = try? JSONSerialization.jsonObject(with: Data(line)) else { continue }
            handle(ThunderstormJSON(any: object))
        }
    }

    private func receiveLog(_ text: String) {
        for line in text.split(separator: "\n") {
            stderrTail.append(String(line))
        }
        if stderrTail.count > 40 { stderrTail.removeFirst(stderrTail.count - 40) }
    }

    /// The reader enqueues this only after all its data and descriptor closure.
    private func streamReachedEnd(_ stream: CommandStream, error: String?) {
        guard openReadEnds.removeValue(forKey: stream) != nil else { return }
        if let error {
            hadFatalError = true
            if failure == nil { failure = error }
        }
        finishAfterOutput()
    }

    /// The read ends are left alone here: the command's last lines can still
    /// be on their way, and each end closes itself at its EOF.
    private func processEnded(status: Int32) {
        guard exitStatus == nil else { return }
        exitStatus = status
        Self.retiring[ObjectIdentifier(self)] = self
        let handle = stdinHandle
        stdinHandle = nil
        writeQueue.async { try? handle?.close() }
        process = nil
        cancelAIQuestions()
        cancelStorageTasks()
        // A descendant may inherit a stream after its parent exits. Readers
        // get time to drain, then close on their own queue without racing read.
        drainDeadline = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, !self.didReportFinish else { return }
            for reader in self.openReadEnds.values { reader.close() }
        }
        finishAfterOutput()
    }

    private func finishAfterOutput() {
        guard let status = exitStatus, openReadEnds.isEmpty, !didReportFinish else { return }
        drainDeadline?.cancel()
        drainDeadline = nil
        processEvents?.finish()
        processEvents = nil
        processEventTask = nil
        defer {
            Self.retiring.removeValue(forKey: ObjectIdentifier(self))
            Self.signingIn.removeValue(forKey: ObjectIdentifier(self))
        }
        // Stopped on purpose (the menu bar unloading a command that had
        // settled) is not a failure.
        let succeeded = (status == 0 || isShuttingDown) && !hadFatalError
        if presentation != .launcher, !succeeded, failure == nil {
            let detail = stderrTail.suffix(6).joined(separator: "\n")
            failure = detail.isEmpty ? String(localized: "The command stopped unexpectedly.") : detail
        }
        reportFinish(succeeded: succeeded)
        guard !didEnd, presentation == .launcher else { return }
        if status != 0, !isShuttingDown, failure == nil {
            let detail = stderrTail.suffix(6).joined(separator: "\n")
            fail(detail.isEmpty ? String(localized: "The command stopped unexpectedly.") : detail)
        }
    }

    private nonisolated static func processExitHandler(
        _ continuation: AsyncStream<ProcessEvent>.Continuation
    ) -> @Sendable (Process) -> Void {
        { continuation.yield(.exited($0.terminationStatus)) }
    }

    private nonisolated static func processDataHandler(
        _ stream: CommandStream,
        _ continuation: AsyncStream<ProcessEvent>.Continuation
    ) -> @Sendable (Data) -> Void {
        { continuation.yield(.data(stream, $0)) }
    }

    private nonisolated static func processStreamEndHandler(
        _ stream: CommandStream,
        _ continuation: AsyncStream<ProcessEvent>.Continuation
    ) -> @Sendable (String?) -> Void {
        { continuation.yield(.streamEnded(stream, $0)) }
    }

    private func reportFinish(succeeded: Bool) {
        guard !didReportFinish else { return }
        didReportFinish = true
        onFinish?(succeeded)
    }

    private func fail(_ message: String) {
        isStarting = false
        failure = message
    }

    // MARK: - Messages from the command

    private func handle(_ message: ThunderstormJSON) {
        onActivity?()
        switch message["t"]?.string {
        case "ready":
            isStarting = false
        case "render":
            guard let tree = message["tree"] else { break }
            switch presentation {
            case .launcher: apply(tree: ThunderstormExtensionNode(json: tree))
            case .menuBar: onRender?(tree)
            case .detached: break
            }
        case "toast":
            showToast(message)
        case "toast-hide":
            if toast?.id == message["id"]?.string { toast = nil }
        case "hud":
            let title = message["title"]?.string ?? ""
            if presentation == .launcher { end(.closeWindow) }
            showHUD(title)
        case "req":
            if let id = message["id"]?.integer {
                respond(to: id, method: message["method"]?.string ?? "", params: message["params"] ?? .null)
            }
        case "cancel":
            // The command no longer wants a request's answer (an AbortSignal).
            if let id = message["id"]?.integer {
                cancelAIQuestion(id)
                storageTasks.removeValue(forKey: id)?.cancel()
            }
        case "form-focus":
            if let id = message["id"]?.string, keyboardFormFieldIDs.contains(id) {
                focusedFormFieldID = id
            }
        case "form-reset":
            if let id = message["id"]?.string, let field = formFields.first(where: { $0.string("id") == id }) {
                resetFormValue(field)
            }
        case "error":
            let text = message["message"]?.string ?? String(localized: "Something went wrong.")
            log.error("Extension \(self.installedExtension.id, privacy: .public)/\(self.command.name, privacy: .public): \(text, privacy: .public)")
            if message["fatal"]?.bool == true { hadFatalError = true }
            guard presentation == .launcher else {
                if hadFatalError, failure == nil { failure = text }
                break
            }
            if message["fatal"]?.bool == true || screen == nil && !isNoView {
                fail(text)
            } else {
                toast = Toast(id: "error", style: "FAILURE", title: text)
                scheduleToastDismissal()
            }
        case "done":
            isFinished = true
            if isRetired || presentation != .launcher {
                shutDown()
                return
            }
            // A no-view command finished. A last toast stays long enough to read.
            if toast != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.end(.closeWindow) }
            } else {
                end(.closeWindow)
            }
        default:
            break
        }
    }

    private func apply(tree: ThunderstormExtensionNode) {
        isStarting = false
        let navigation = tree.children.first { $0.type == "navigation" }
        let newDepth = navigation?["depth"]?.integer ?? 1
        let previousScreenType = screen?.type
        let newScreen = tree.screen
        if newDepth != depth || newScreen?.type != previousScreenType {
            // A new screen: its own highlight, search, dropdown and form.
            selectedItemID = nil
            dropdownValue = nil
            focusedFormFieldID = nil
            openSubmenuID = nil
            if newDepth != depth {
                searchText = ""
                recentSearchTexts = []
                formValues = [:]
                onSearchTextReset?()
            }
        }
        depth = newDepth
        screen = newScreen
        adoptControlledSearchText()
        seedFormValues()
        reconcileSelection()
        reconcileDropdown()
        if newScreen?.type == "form", focusedFormFieldID == nil {
            // The keyboard starts in the form, the way a form opens.
            focusedFormFieldID = initialFormFocus
        }
        if let openSubmenuID, ThunderstormExtensionAction.submenu(openSubmenuID, in: actionPanel) == nil {
            self.openSubmenuID = nil
        }
        refreshChrome()
    }

    /// A list or grid that controls its own search text (`searchText`): a
    /// value the command set itself goes into the field. An echo of what was
    /// typed does not, or a fast typist would see the field jump back.
    private func adoptControlledSearchText() {
        guard searchesInHeader, let controlled = screen?["searchText"]?.string,
              controlled != searchText, !recentSearchTexts.contains(controlled) else { return }
        searchText = controlled
        onSearchTextReset?()
    }

    /// Tells the launcher to redraw its header and footer when they change.
    private func refreshChrome() {
        let signature = [
            screen?.type ?? "-",
            String(depth),
            searchPlaceholder,
            dropdownValue ?? "",
            String(dropdownItems.count),
            actions.map(\.title).joined(separator: "|"),
            toast.map { [$0.primary?.title ?? "", $0.secondary?.title ?? ""].joined(separator: "|") } ?? "",
        ].joined(separator: "\u{1F}")
        guard signature != chromeSignature else { return }
        chromeSignature = signature
        chromeRevision &+= 1
    }

    // MARK: - Feedback

    /// A short line after the window closed; never in the background.
    private func showHUD(_ title: String) {
        guard !isBackground else { return }
        ThunderstormExtensionFeedback.showHUD(title)
    }

    private func showToast(_ message: ThunderstormJSON) {
        // With the launcher gone, a toast is the confirmation after it.
        if presentation != .launcher || didEnd {
            if message["style"]?.string != "ANIMATED", let title = message["title"]?.string {
                showHUD(title)
            }
            return
        }
        func action(_ json: ThunderstormJSON?) -> Toast.Action? {
            guard let json, !json.isNull, let title = json["title"]?.string else { return nil }
            return Toast.Action(title: title, handler: json["handler"]?.handlerID, shortcut: json["shortcut"])
        }
        toast = Toast(
            id: message["id"]?.string ?? UUID().uuidString,
            style: message["style"]?.string ?? "SUCCESS",
            title: message["title"]?.string ?? "",
            message: message["message"]?.string,
            primary: action(message["primaryAction"]),
            secondary: action(message["secondaryAction"])
        )
        if toast?.style != "ANIMATED" {
            scheduleToastDismissal()
        } else {
            toastDismissal?.cancel()
        }
        refreshChrome()
    }

    /// A toast of Droppy's own, in the launcher's footer.
    private func showLocalToast(_ title: String, failure: Bool) {
        guard presentation == .launcher, !didEnd else {
            if !failure { showHUD(title) }
            return
        }
        toast = Toast(id: "droppy", style: failure ? "FAILURE" : "SUCCESS", title: title)
        scheduleToastDismissal()
    }

    private func scheduleToastDismissal() {
        toastDismissal?.cancel()
        let id = toast?.id
        toastDismissal = Task { @MainActor [weak self] in
            // A toast with an action stays a little longer, to be reached.
            let seconds: UInt64 = self?.toast?.primary != nil ? 6 : 3
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled, self?.toast?.id == id else { return }
            self?.toast = nil
            self?.refreshChrome()
        }
    }

    // MARK: - Requests

    private func cancelStorageTasks() {
        for task in storageTasks.values { task.cancel() }
        storageTasks.removeAll()
    }

    private func respond(to id: Int, method: String, params: ThunderstormJSON) {
        func reply(_ result: Any? = nil) {
            send(["t": "res", "id": id, "result": result ?? NSNull()])
        }
        func refuse(_ error: String) {
            send(["t": "res", "id": id, "error": error])
        }
        /// Nothing in the background may open a window or ask a question;
        /// the request succeeds without doing anything.
        let isQuiet = isBackground

        switch method {
        case "localStorage.getItem", "localStorage.setItem", "localStorage.removeItem", "localStorage.allItems", "localStorage.clear":
            guard process != nil, !isShuttingDown, storageTasks[id] == nil else { return }
            let directory = ThunderstormExtensionStore.supportDirectory.appendingPathComponent(installedExtension.id, isDirectory: true)
            storageTasks[id] = Task { [weak self] in
                defer { self?.storageTasks[id] = nil }
                do {
                    let value = try await ThunderstormExtensionLocalStorage.shared.perform(method, params: params, directory: directory)
                    try Task.checkCancellation()
                    self?.send(["t": "res", "id": id, "result": value.foundationValue])
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.send(["t": "res", "id": id, "error": error.localizedDescription])
                }
            }
        case "clipboard.copy":
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if let file = params["file"]?.string {
                pasteboard.writeObjects([URL(fileURLWithPath: (file as NSString).expandingTildeInPath) as NSURL])
            } else {
                if let html = params["html"]?.string { pasteboard.setString(html, forType: .html) }
                pasteboard.setString(params["text"]?.string ?? "", forType: .string)
            }
            if params["concealed"]?.bool == true {
                pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            }
            reply()
        case "clipboard.paste":
            guard !isQuiet else { return reply() }
            let text = params["text"]?.string ?? ""
            if presentation == .launcher { end(.closeWindow) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                ThunderstormTextInsertion.paste(text)
            }
            reply()
        case "clipboard.readText":
            reply(Self.clipboardContent(offset: params["offset"]?.integer ?? 0)?["text"])
        case "clipboard.read":
            reply(Self.clipboardContent(offset: params["offset"]?.integer ?? 0) ?? [:])
        case "clipboard.clear":
            NSPasteboard.general.clearContents()
            reply()
        case "open":
            guard !isQuiet else { return reply() }
            let target = params["target"]?.string ?? ""
            open(target: target, application: params["application"]?.string)
            reply()
        case "closeMainWindow":
            if presentation == .launcher { end(.closeWindow) }
            reply()
        case "popToRoot":
            if presentation == .launcher { end(.popToRoot) }
            reply()
        case "clearSearchBar":
            if presentation == .launcher {
                searchText = ""
                onSearchTextReset?()
            }
            reply()
        case "showInFinder":
            guard !isQuiet else { return reply() }
            let url = URL(fileURLWithPath: ((params["target"]?.string ?? "") as NSString).expandingTildeInPath)
            if presentation == .launcher { end(.closeWindow) }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            reply()
        case "trash":
            for path in params["paths"]?.array?.compactMap(\.string) ?? [] {
                try? FileManager.default.trashItem(at: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), resultingItemURL: nil)
            }
            reply()
        case "getSelectedText":
            if let text = ThunderstormExtensionSystem.selectedText() {
                reply(text)
            } else {
                refuse("Unable to get selected text from frontmost application")
            }
        case "getSelectedFinderItems":
            Task { [weak self] in
                let paths = await ThunderstormExtensionSystem.selectedFinderItems()
                guard let self, self.process != nil, !self.isShuttingDown else { return }
                if let paths {
                    self.send(["t": "res", "id": id, "result": paths.map { ["path": $0] }])
                } else {
                    self.send(["t": "res", "id": id, "error": "Finder selection is unavailable or the request timed out"])
                }
            }
        case "getFrontmostApplication":
            if let app = ThunderstormExtensionSystem.frontmostApplication() {
                reply(app)
            } else {
                refuse("No frontmost application")
            }
        case "getApplications":
            reply(ThunderstormExtensionSystem.applications(opening: params["target"]?.string))
        case "getDefaultApplication":
            if let app = ThunderstormExtensionSystem.defaultApplication(for: params["target"]?.string ?? "") {
                reply(app)
            } else {
                refuse("No application opens this")
            }
        case "confirmAlert":
            guard !isQuiet else { return reply(false) }
            let accepted = ThunderstormExtensionFeedback.confirm(
                title: params["title"]?.string ?? "",
                message: params["message"]?.string,
                primaryTitle: params["primaryTitle"]?.string,
                dismissTitle: params["dismissTitle"]?.string,
                destructive: params["destructive"]?.bool ?? false
            )
            // The dialog had the keyboard; the command is still on the
            // launcher, which takes it back.
            if presentation == .launcher, !didEnd,
               let launcher = ThunderstormWindowController.shared.window, launcher.isVisible {
                launcher.makeKey()
            }
            reply(accepted)
        case "openPreferences":
            guard !isQuiet else { return reply() }
            if presentation == .launcher { end(.closeWindow) }
            ThunderstormExtensionFeedback.openPreferences(for: installedExtension)
            reply()
        case "metadata":
            ThunderstormExtensionConfiguration.shared.setSubtitle(params["subtitle"]?.string, installedExtension.id, command.name)
            reply()
        case "launchCommand":
            let callerIsInPanel = presentation == .launcher && !didEnd
            // A background run opens nothing: it may start another command
            // only in the background too (`quiet`).
            if let refusal = ThunderstormExtensionLauncher.launch(
                request: params,
                from: installedExtension,
                callerIsInPanel: callerIsInPanel,
                quiet: isQuiet
            ) {
                if !isQuiet { showLocalToast(refusal.message, failure: true) }
                refuse(refusal.message)
            } else {
                reply()
            }
        case "oauth.authorize":
            guard !isQuiet else {
                return refuse("Signing in needs you: it cannot happen in the background.")
            }
            authorize(requestID: id, params: params)
        case "oauth.setTokens":
            ThunderstormExtensionOAuth.setTokens(
                params["tokens"] ?? .null,
                providerID: params["providerId"]?.string ?? "default",
                providerName: params["providerName"]?.string,
                for: installedExtension
            )
            reply()
        case "oauth.getTokens":
            reply(ThunderstormExtensionOAuth.tokens(providerID: params["providerId"]?.string ?? "default", for: installedExtension)?.foundationValue)
        case "oauth.removeTokens":
            ThunderstormExtensionOAuth.removeTokens(providerID: params["providerId"]?.string ?? "default", for: installedExtension)
            reply()
        case "ai.ask":
            askAI(requestID: id, params: params)
        default:
            refuse("\(method) is not available in Allie.")
        }
    }

    private func open(target: String, application: String?) {
        // A Raycast-shaped extension link stays inside Droppy.
        if let url = URL(string: target), url.scheme?.lowercased() == "raycast" {
            if presentation == .launcher { end(.closeWindow) }
            Task { await ThunderstormDeeplinks.handle(url, origin: .inApp) }
            return
        }
        let url: URL
        if let parsed = URL(string: target), parsed.scheme != nil, !target.hasPrefix("/") {
            url = parsed
        } else {
            url = URL(fileURLWithPath: (target as NSString).expandingTildeInPath)
        }
        if presentation == .launcher { end(.closeWindow) }
        if let application, let appURL = ThunderstormExtensionSystem.applicationURL(named: application) {
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    private func end(_ ending: Ending) {
        guard !didEnd else { return }
        didEnd = true
        onEnd?(ending)
    }

    /// The clipboard now (`offset` 0) or one of the five items before it in
    /// Droppy's clipboard history, as `Clipboard.read` returns it. The API
    /// allows offsets 0 to 5; anything else reads nothing, so a command
    /// cannot walk the whole history.
    private static func clipboardContent(offset: Int) -> [String: Any]? {
        guard (0...5).contains(offset) else { return nil }
        if offset == 0 {
            let pasteboard = NSPasteboard.general
            var content: [String: Any] = [:]
            if let text = pasteboard.string(forType: .string) { content["text"] = text }
            if let html = pasteboard.string(forType: .html) { content["html"] = html }
            if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
               let file = urls.first {
                content["file"] = file.path
                if content["text"] == nil { content["text"] = file.lastPathComponent }
            }
            return content
        }
        let history = ClipboardManager.shared.history.filter { !$0.isConcealed }
        guard history.indices.contains(offset) else { return nil }
        let item = history[offset]
        switch item.type {
        case .file:
            let path = item.content ?? ""
            return ["file": path, "text": (path as NSString).lastPathComponent]
        case .image:
            var content: [String: Any] = ["text": item.ocrText ?? ""]
            if let path = item.imageFilePath { content["file"] = path }
            return content
        default:
            return ["text": item.content ?? ""]
        }
    }

    // MARK: - Signing in

    /// `OAuth.PKCEClient.authorize`: the launcher steps aside for the
    /// browser, and the command comes back when the sign-in is over.
    private func authorize(requestID id: Int, params: ThunderstormJSON) {
        isAwaitingSignIn = true
        if presentation == .launcher, !didEnd {
            ThunderstormWindowController.shared.close()
        }
        let installedExtension = installedExtension
        Task { @MainActor [weak self] in
            let result = await ThunderstormExtensionOAuth.authorize(params, for: installedExtension)
            guard let self, !self.isShuttingDown else { return }
            self.isAwaitingSignIn = false
            Self.signingIn.removeValue(forKey: ObjectIdentifier(self))
            switch result {
            case .success(let code):
                self.send(["t": "res", "id": id, "result": ["authorizationCode": code]])
            case .failure(let error):
                self.send(["t": "res", "id": id, "error": error.message])
            }
            let wasSetAside = self.wasSetAsideForSignIn
            self.wasSetAsideForSignIn = false
            guard self.process != nil else { return }
            guard self.presentation == .launcher else {
                // A menu bar or background command whose owner let go of it
                // meanwhile (its tile switched off, its extension removed)
                // ends now; nothing would ever stop its process otherwise.
                if wasSetAside { self.stop() }
                return
            }
            // Back on screen where it was: the launcher reopens on it.
            if wasSetAside || !ThunderstormWindowController.shared.isVisible {
                ThunderstormExtensionLauncher.reattach(self)
            }
        }
    }

    // MARK: - AI

    /// `AI.ask`: Thunderstorm AI answers, once the extension may ask
    /// (`ThunderstormExtensionAI`). Each piece of the answer goes back as a
    /// `chunk` line as it arrives, then the whole answer as the request's
    /// result. Every reply carries the AI state, so the command's
    /// `environment.canAccess(AI)` follows the extension's answer.
    private func askAI(requestID id: Int, params: ThunderstormJSON) {
        openAIQuestions.insert(id)
        guard ThunderstormAI.isEnabled else {
            return finishAIQuestion(id, error: ThunderstormAIError.disabled.message)
        }
        switch ThunderstormExtensionAI.decision(for: installedExtension.id) {
        case .allowed:
            runAIQuestion(id, params: params)
        case .denied:
            finishAIQuestion(id, error: ThunderstormExtensionAI.notAllowedMessage(installedExtension))
        case nil:
            // Only a command the user started may ask: one in the
            // background never opens a dialog.
            guard !isBackground, presentation != .detached else {
                return finishAIQuestion(id, error: ThunderstormExtensionAI.needsAnswerMessage(installedExtension))
            }
            let launcher = presentation == .launcher && !didEnd ? ThunderstormWindowController.shared.window : nil
            ThunderstormExtensionAI.requestAccess(for: installedExtension, over: launcher) { [weak self] allowed in
                guard let self, self.openAIQuestions.contains(id) else { return }
                // The dialog had the keyboard; the command is still on the
                // launcher, which takes it back.
                if self.presentation == .launcher, !self.didEnd,
                   let window = ThunderstormWindowController.shared.window, window.isVisible {
                    window.makeKey()
                }
                if allowed {
                    self.runAIQuestion(id, params: params)
                } else {
                    self.finishAIQuestion(id, error: ThunderstormExtensionAI.notAllowedMessage(self.installedExtension))
                }
            }
        }
    }

    private func runAIQuestion(_ id: Int, params: ThunderstormJSON) {
        guard openAIQuestions.contains(id), process != nil, !isShuttingDown else { return }
        let question = ThunderstormExtensionAI.question(from: params)
        let events = ThunderstormAI.stream(messages: question.messages, model: question.model, options: question.options)
        aiTasks[id] = Task { @MainActor [weak self] in
            var answer = ""
            do {
                for try await event in events {
                    guard !Task.isCancelled else { return }
                    if case .text(let delta) = event, !delta.isEmpty {
                        answer += delta
                        self?.send(["t": "chunk", "id": id, "text": delta])
                        // Still busy: a menu bar command is not unloaded
                        // while its answer arrives.
                        self?.onActivity?()
                    }
                }
                guard !Task.isCancelled else { return }
                self?.finishAIQuestion(id, result: answer)
            } catch {
                guard !Task.isCancelled else { return }
                self?.finishAIQuestion(id, error: error.localizedDescription)
            }
        }
    }

    /// The question's answer or why there is none, once.
    private func finishAIQuestion(_ id: Int, result: String? = nil, error: String? = nil) {
        aiTasks[id] = nil
        guard openAIQuestions.remove(id) != nil else { return }
        var message: [String: Any] = [
            "t": "res",
            "id": id,
            "ai": ThunderstormExtensionAI.hostState(for: installedExtension.id),
        ]
        if let error {
            message["error"] = error
        } else {
            message["result"] = result ?? ""
        }
        send(message)
    }

    /// The command's AbortSignal: the request stops, and no answer is sent.
    private func cancelAIQuestion(_ id: Int) {
        openAIQuestions.remove(id)
        aiTasks.removeValue(forKey: id)?.cancel()
    }

    /// The command is ending: every question it asked stops.
    private func cancelAIQuestions() {
        openAIQuestions.removeAll()
        for task in aiTasks.values { task.cancel() }
        aiTasks.removeAll()
    }

    // MARK: - Input from the launcher

    /// The launcher's search field while the command is on screen.
    func setSearchText(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        recentSearchTexts.append(text)
        if recentSearchTexts.count > 12 { recentSearchTexts.removeFirst(recentSearchTexts.count - 12) }
        reconcileSelection()
        guard let screen, let handler = screen.handler("onSearchTextChange") else { return }
        searchDebounce?.cancel()
        if screen.bool("throttle") == true {
            searchDebounce = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled else { return }
                self?.call(handler, [text])
            }
        } else {
            call(handler, [text])
        }
    }

    func call(_ handler: String, _ args: [Any] = []) {
        send(["t": "call", "handler": handler, "args": args])
    }

    /// Escape, or ← on an empty field. Returns false on the command's first
    /// screen, where the launcher goes back to its own search.
    @discardableResult
    func pop() -> Bool {
        guard depth > 1 else { return false }
        send(["t": "pop"])
        return true
    }

    // MARK: - Lists and grids

    /// Whether the command filters its own list (it listens to the search
    /// text) or leaves filtering to Droppy.
    var filtersLocally: Bool {
        guard let screen else { return false }
        if let filtering = screen["filtering"] {
            if let enabled = filtering.bool { return enabled }
            return true
        }
        return screen.handler("onSearchTextChange") == nil
    }

    /// The rows under their section titles, filtered by the search text.
    var sections: [(title: String?, items: [ThunderstormExtensionNode])] {
        guard let screen else { return [] }
        let itemType = screen.type == "grid" ? "grid-item" : "list-item"
        let sectionType = screen.type == "grid" ? "grid-section" : "list-section"
        var out: [(String?, [ThunderstormExtensionNode])] = []
        var loose: [ThunderstormExtensionNode] = []
        for child in screen.content {
            if child.type == sectionType {
                let items = child.descendants(ofType: itemType).filter(matchesSearch)
                if !items.isEmpty { out.append((child.string("title"), items)) }
            } else if child.type == itemType {
                if matchesSearch(child) { loose.append(child) }
            } else {
                let nested = child.descendants(ofType: itemType).filter(matchesSearch)
                loose += nested
            }
        }
        if !loose.isEmpty { out.insert((nil, loose), at: 0) }
        return out
    }

    var items: [ThunderstormExtensionNode] { sections.flatMap(\.items) }

    private func matchesSearch(_ item: ThunderstormExtensionNode) -> Bool {
        guard filtersLocally else { return true }
        let query = searchText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return true }
        let haystack = ([item.string("title"), item.string("subtitle")].compactMap { $0 }
            + (item["keywords"]?.array?.compactMap(\.string) ?? []))
            .joined(separator: " ").lowercased()
        return query.split(separator: " ").allSatisfy { haystack.contains($0) }
    }

    var selectedItem: ThunderstormExtensionNode? {
        guard let selectedItemID else { return nil }
        return items.first { itemKey($0) == selectedItemID }
    }

    /// An item's identity across renders: its own `id`, else its title.
    func itemKey(_ item: ThunderstormExtensionNode) -> String {
        item.string("id") ?? item.string("title").map { "title:" + $0 } ?? item.id
    }

    private func reconcileSelection() {
        let all = items
        if let selectedItemID, all.contains(where: { itemKey($0) == selectedItemID }) { return }
        if let wanted = screen?.string("selectedItemId"), all.contains(where: { itemKey($0) == wanted }) {
            select(wanted, notify: false)
            return
        }
        select(all.first.map(itemKey), notify: true)
    }

    func select(_ key: String?, notify: Bool = true) {
        guard key != selectedItemID else { return }
        selectedItemID = key
        openSubmenuID = nil
        if notify, let key, let handler = screen?.handler("onSelectionChange") {
            let item = items.first { itemKey($0) == key }
            call(handler, [item?.string("id") ?? NSNull()])
        }
        // Each row can bring its own actions.
        refreshChrome()
    }

    func moveSelection(by offset: Int) {
        let all = items
        guard !all.isEmpty else { return }
        let current = all.firstIndex { itemKey($0) == selectedItemID } ?? -1
        let next = min(max(current + offset, 0), all.count - 1)
        select(itemKey(all[next]))
        navigationTick &+= 1
        loadMoreIfNeeded(at: next, count: all.count)
    }

    private func loadMoreIfNeeded(at index: Int, count: Int) {
        guard let pagination = screen?["pagination"], pagination["hasMore"]?.bool == true,
              let handler = pagination["onLoadMore"]?.handlerID, index >= count - 3 else { return }
        call(handler)
    }

    var gridColumns: Int {
        min(max(screen?["columns"]?.integer ?? 5, 1), 64)
    }

    // MARK: - The launcher's header

    /// Whether the launcher's search field is this screen's search bar. A
    /// form or a detail page has none; its title is the chip beside it.
    var searchesInHeader: Bool {
        guard let type = screen?.type else { return true }
        return type == "list" || type == "grid"
    }

    var searchPlaceholder: String {
        guard searchesInHeader else { return "" }
        if let placeholder = screen?.string("searchBarPlaceholder"), !placeholder.isEmpty { return placeholder }
        return String(localized: "Search \(title)…")
    }

    /// The dropdown at the end of the search bar (`List.Dropdown`).
    var searchBarDropdown: ThunderstormExtensionNode? {
        guard searchesInHeader, let accessory = screen?.slot("searchBarAccessory"),
              accessory.type == "dropdown" else { return nil }
        return accessory
    }

    var dropdownItems: [ThunderstormExtensionNode] {
        searchBarDropdown?.descendants(ofType: "dropdown-item") ?? []
    }

    var dropdownTitle: String? {
        let items = dropdownItems
        let item = items.first { $0.string("value") == dropdownValue } ?? items.first
        return item?.string("title") ?? item?.string("value")
    }

    /// The dropdown's value: the command's own when it controls it, else the
    /// one chosen here, else the stored or default one, reported to the
    /// command once, as a dropdown does when it first mounts.
    private func reconcileDropdown() {
        guard let dropdown = searchBarDropdown else {
            if dropdownValue != nil { dropdownValue = nil }
            return
        }
        if let controlled = dropdown.string("value") {
            if dropdownValue != controlled { dropdownValue = controlled }
            return
        }
        guard dropdownValue == nil else { return }
        let values = dropdownItems.compactMap { $0.string("value") }
        let stored = dropdown.bool("storeValue") == true
            ? UserDefaults.standard.string(forKey: dropdownStoreKey(dropdown))
            : nil
        guard let initial = [stored, dropdown.string("defaultValue")].compactMap({ $0 }).first(where: { values.contains($0) })
                ?? values.first else { return }
        dropdownValue = initial
        if let handler = dropdown.handler("onChange") { call(handler, [initial]) }
    }

    func selectDropdownValue(_ value: String) {
        guard let dropdown = searchBarDropdown else { return }
        dropdownValue = value
        if dropdown.bool("storeValue") == true {
            UserDefaults.standard.set(value, forKey: dropdownStoreKey(dropdown))
        }
        if let handler = dropdown.handler("onChange") { call(handler, [value]) }
        refreshChrome()
    }

    private func dropdownStoreKey(_ dropdown: ThunderstormExtensionNode) -> String {
        Self.dropdownStorePrefix(installedExtension.id) + command.name + "." + (dropdown.string("id") ?? "")
    }

    /// Where a search bar dropdown that stores its value keeps it, for every
    /// command of an extension.
    static func dropdownStorePrefix(_ extensionID: String) -> String {
        "thunderstormExtensionDropdown." + extensionID + "."
    }

    // MARK: - Keyboard

    /// The fields ↑, ↓ and Tab move through: the ones that take typing.
    private static let typedFieldTypes: Set<String> = ["form-textfield", "form-password", "form-textarea"]

    var keyboardFormFieldIDs: [String] {
        formFields.filter { Self.typedFieldTypes.contains($0.type) }.compactMap { $0.string("id") }
    }

    private var initialFormFocus: String? {
        let fields = formFields.filter { Self.typedFieldTypes.contains($0.type) }
        return (fields.first { $0.bool("autoFocus") == true } ?? fields.first)?.string("id")
    }

    func moveFormFocus(by offset: Int) {
        let ids = keyboardFormFieldIDs
        guard !ids.isEmpty else { return }
        let current = focusedFormFieldID.flatMap(ids.firstIndex(of:)) ?? (offset > 0 ? -1 : ids.count)
        focusedFormFieldID = ids[min(max(current + offset, 0), ids.count - 1)]
    }

    /// A text area keeps ↑, ↓ and Return for its own lines.
    var isEditingTextArea: Bool {
        guard let focusedFormFieldID else { return false }
        return formFields.first { $0.string("id") == focusedFormFieldID }?.type == "form-textarea"
    }

    /// A form event: `{ target: { id, value }, type }`.
    private func sendFormFocusEvent(_ type: String, to id: String, handler name: String) {
        guard let field = formFields.first(where: { $0.string("id") == id }),
              let handler = field.handler(name) else { return }
        let event: [String: Any] = [
            "target": ["id": id, "value": formValues[id]?.foundationValue ?? NSNull()],
            "type": type,
        ]
        call(handler, [event])
    }

    func scrollDetail(by delta: CGFloat) {
        detailScroll = DetailScroll(tick: detailScroll.tick &+ 1, delta: delta)
    }

    // MARK: - Actions

    /// The action panel for what is highlighted.
    var actionPanel: ThunderstormExtensionNode? {
        guard let screen else { return nil }
        switch screen.type {
        case "list", "grid":
            if let item = selectedItem, let panel = item.slot("actions") { return panel }
            if items.isEmpty,
               let empty = screen.content.first(where: { $0.type == "list-empty-view" || $0.type == "grid-empty-view" }),
               let panel = empty.slot("actions") {
                return panel
            }
            return screen.slot("actions")
        default:
            return screen.slot("actions")
        }
    }

    var actions: [ThunderstormExtensionAction] {
        ThunderstormExtensionAction.flatten(actionPanel)
    }

    var primaryAction: ThunderstormExtensionAction? { actions.first }

    var secondaryAction: ThunderstormExtensionAction? { actions.dropFirst().first }

    /// The submenu the ⌘K menu is showing, when one is open.
    var openedSubmenu: ThunderstormExtensionNode? {
        openSubmenuID.flatMap { ThunderstormExtensionAction.submenu($0, in: actionPanel) }
    }

    /// Opens a submenu's level in the ⌘K menu and tells the command.
    func openSubmenu(_ node: ThunderstormExtensionNode) {
        openSubmenuID = node.id
        if let handler = node.handler("onOpen") { call(handler) }
    }

    /// Back to the level the open submenu sits in.
    func closeSubmenu() {
        guard let openSubmenuID else { return }
        // The parent submenu, when this one sits inside another.
        self.openSubmenuID = Self.parentSubmenuID(of: openSubmenuID, in: actionPanel)
    }

    /// The ⌘K menu opens on the panel's first level again.
    func resetSubmenu() {
        if openSubmenuID != nil { openSubmenuID = nil }
    }

    private static func parentSubmenuID(of id: String, in panel: ThunderstormExtensionNode?) -> String? {
        guard let panel else { return nil }
        func search(_ node: ThunderstormExtensionNode, parent: String?) -> String?? {
            for child in node.content {
                if child.id == id { return .some(parent) }
                if child.type == "action" { continue }
                let nextParent = child.type == "action-panel-submenu" ? child.id : parent
                if let found = search(child, parent: nextParent) { return found }
            }
            return nil
        }
        return search(panel, parent: nil) ?? nil
    }

    /// A form submits on ⌘↵; everything else runs its first action on ↵.
    var primaryKeyCaps: [String] {
        screen?.type == "form" ? ["⌘", "↵"] : ["↵"]
    }

    func perform(_ action: ThunderstormExtensionAction) {
        openSubmenuID = nil
        let node = action.node
        let handler = node.handler("handler")
        switch action.kind {
        case "copy":
            let content = node.string("content") ?? ""
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(content, forType: .string)
            if node.bool("concealed") == true {
                pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            }
            if let handler { call(handler, [content]) }
            end(.closeWindow)
            ThunderstormExtensionFeedback.showHUD(String(localized: "Copied to Clipboard"))
        case "paste":
            let content = node.string("content") ?? ""
            if let handler { call(handler, [content]) }
            end(.closeWindow)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                ThunderstormTextInsertion.paste(content)
            }
        case "open":
            if let handler { call(handler, [node.string("target") ?? ""]) }
            open(target: node.string("target") ?? "", application: node.string("application"))
        case "show-in-finder":
            let url = URL(fileURLWithPath: ((node.string("target") ?? "") as NSString).expandingTildeInPath)
            if let handler { call(handler, [url.path]) }
            end(.closeWindow)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        case "trash":
            let paths = node["paths"]?.array?.compactMap(\.string) ?? []
            for path in paths {
                try? FileManager.default.trashItem(at: URL(fileURLWithPath: (path as NSString).expandingTildeInPath), resultingItemURL: nil)
            }
            if let handler { call(handler, [paths]) }
        case "submit":
            guard let handler else { return }
            call(handler, [formValues.mapValues(\.foundationValue)])
        case "quicklook":
            toggleQuickLook()
        case "pick-date":
            pickDate(node, handler: handler)
        case "create-quicklink":
            createQuicklink(node["quicklink"])
        case "create-snippet":
            createSnippet(node["snippet"])
        default:
            if let handler { call(handler) }
        }
    }

    /// `Action.ToggleQuickLook`: the highlighted row's `quickLook` file.
    private func toggleQuickLook() {
        guard let path = selectedItem?["quickLook"]?["path"]?.string, !path.isEmpty else {
            showLocalToast(String(localized: "Nothing to preview."), failure: true)
            return
        }
        ThunderstormQuickLook.shared.toggle(URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
    }

    /// `Action.PickDate`: a date, or none, handed to its `onChange`.
    private func pickDate(_ node: ThunderstormExtensionNode, handler: String?) {
        let includesTime = node.string("dateType") != "date"
        let answer = ThunderstormExtensionFeedback.pickDate(
            title: node.string("title") ?? String(localized: "Pick Date"),
            includesTime: includesTime,
            minimum: node["min"]?.date,
            maximum: node["max"]?.date
        )
        if presentation == .launcher, !didEnd,
           let launcher = ThunderstormWindowController.shared.window, launcher.isVisible {
            launcher.makeKey()
        }
        guard let answer, let handler else { return }
        switch answer {
        case .date(let date):
            call(handler, [["$date": ISO8601DateFormatter().string(from: date)]])
        case .cleared:
            call(handler, [NSNull()])
        }
    }

    /// `Action.CreateQuicklink`: Thunderstorm's quicklink editor, filled in.
    private func createQuicklink(_ quicklink: ThunderstormJSON?) {
        let application: String?
        if let app = quicklink?["application"], !app.isNull {
            application = app.string ?? app["bundleId"]?.string ?? app["path"]?.string ?? app["name"]?.string
        } else {
            application = nil
        }
        var symbol: String?
        if let icon = quicklink?["icon"]?.string, icon.hasPrefix("droppy-icon:") {
            symbol = ThunderstormExtensionIcons.symbolName(forIcon: String(icon.dropFirst("droppy-icon:".count)))
        }
        ThunderstormLibraryEditors.presentQuicklinkEditor(ThunderstormLibraryEditors.QuicklinkPrefill(
            name: quicklink?["name"]?.string,
            link: quicklink?["link"]?.string,
            application: application,
            symbolName: symbol
        ))
    }

    /// `Action.CreateSnippet`: Thunderstorm's snippet editor, filled in.
    private func createSnippet(_ snippet: ThunderstormJSON?) {
        ThunderstormLibraryEditors.presentSnippetEditor(ThunderstormLibraryEditors.SnippetPrefill(
            name: snippet?["name"]?.string,
            text: snippet?["text"]?.string,
            keyword: snippet?["keyword"]?.string
        ))
    }

    func performToastAction(_ action: Toast.Action) {
        guard let handler = action.handler else { return }
        call(handler, [])
    }

    // MARK: - Forms

    var formFields: [ThunderstormExtensionNode] {
        guard let screen, screen.type == "form" else { return [] }
        return screen.content.flatMap { node -> [ThunderstormExtensionNode] in
            node.type.hasPrefix("form-") ? [node] : node.descendants(ofType: "form-textfield")
        }
    }

    private func seedFormValues() {
        for field in formFields {
            guard let id = field.string("id") else { continue }
            if let value = field["value"], !value.isNull {
                formValues[id] = value
            } else if formValues[id] == nil {
                formValues[id] = Self.startingValue(of: field)
            }
        }
    }

    /// A field's value before anyone touched it.
    private static func startingValue(of field: ThunderstormExtensionNode) -> ThunderstormJSON {
        if let value = field["defaultValue"], !value.isNull { return value }
        switch field.type {
        case "form-checkbox": return .bool(false)
        case "form-tagpicker", "form-filepicker": return .array([])
        case "form-dropdown":
            let first = field.descendants(ofType: "dropdown-item").first?.string("value")
            return first.map { .string($0) } ?? .string("")
        case "form-datepicker": return .null
        default: return .string("")
        }
    }

    /// A field's `reset()`: back to its starting value, told to the field.
    private func resetFormValue(_ field: ThunderstormExtensionNode) {
        setFormValue(Self.startingValue(of: field), for: field)
    }

    func setFormValue(_ value: ThunderstormJSON, for field: ThunderstormExtensionNode) {
        guard let id = field.string("id") else { return }
        formValues[id] = value
        if let handler = field.handler("onChange") {
            call(handler, [value.foundationValue])
        }
    }
}

/// One pipe, with reads and closure on its own queue. The source's cancel
/// handler is the only place that closes a watched descriptor.
private final class ThunderstormExtensionOutputReader: @unchecked Sendable {
    private let handle: FileHandle
    private let queue = DispatchQueue(label: "app.getdroppy.thunderstorm.extension.output", qos: .userInitiated)
    private let onData: @Sendable (Data) -> Void
    private let onEnd: @Sendable (String?) -> Void
    // Only touched on queue after initialization.
    private var source: DispatchSourceRead?
    private var ended = false
    private var endError: String?

    init(handle: FileHandle, onData: @escaping @Sendable (Data) -> Void, onEnd: @escaping @Sendable (String?) -> Void) throws {
        self.handle = handle
        self.onData = onData
        self.onEnd = onEnd
        let flags = fcntl(handle.fileDescriptor, F_GETFL)
        guard flags >= 0, fcntl(handle.fileDescriptor, F_SETFL, flags | O_NONBLOCK) >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    func start() {
        queue.async { [self] in
            guard !ended, source == nil else { return }
            let source = DispatchSource.makeReadSource(fileDescriptor: handle.fileDescriptor, queue: queue)
            source.setEventHandler(handler: Self.readHandler(self))
            source.setCancelHandler(handler: Self.cancelHandler(self))
            self.source = source
            source.activate()
        }
    }

    func close() {
        queue.async { [self] in
            readAvailable()
            finish()
        }
    }

    private func readAvailable() {
        guard !ended else { return }
        var buffer = [UInt8](repeating: 0, count: 65_536)
        // A child flooding a pipe must still let a queued close take its turn.
        for _ in 0..<8 {
            let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
            if count > 0 {
                onData(Data(buffer[0..<count]))
            } else if count == 0 {
                finish()
                return
            } else {
                let error = errno
                if error == EAGAIN || error == EWOULDBLOCK || error == EINTR { return }
                finish(NSError(domain: NSPOSIXErrorDomain, code: Int(error)).localizedDescription)
                return
            }
        }
    }

    private func finish(_ error: String? = nil) {
        guard !ended else { return }
        ended = true
        endError = error
        if let source {
            self.source = nil
            source.cancel()
        } else {
            sourceCancelled()
        }
    }

    private func sourceCancelled() {
        try? handle.close()
        onEnd(endError)
    }

    private nonisolated static func readHandler(_ reader: ThunderstormExtensionOutputReader) -> @Sendable () -> Void {
        { reader.readAvailable() }
    }

    private nonisolated static func cancelHandler(_ reader: ThunderstormExtensionOutputReader) -> @Sendable () -> Void {
        { reader.sourceCancelled() }
    }
}

/// Every command uses this one transaction path. The stable lock file also
/// coordinates Droppy and DroppyDev, which share the extension support folder.
private actor ThunderstormExtensionLocalStorage {
    static let shared = ThunderstormExtensionLocalStorage()

    func perform(_ method: String, params: ThunderstormJSON, directory: URL) async throws -> ThunderstormJSON {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lockURL = directory.appendingPathComponent(".local-storage.lock")
        let descriptor = lockURL.path.withCString { Darwin.open($0, O_CREAT | O_RDWR | O_CLOEXEC, mode_t(0o600)) }
        guard descriptor >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { Darwin.close(descriptor) }
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let error = errno
            guard error == EAGAIN || error == EWOULDBLOCK || error == EINTR else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        defer { _ = flock(descriptor, LOCK_UN) }
        // No suspension inside the read-modify-write transaction.
        try Task.checkCancellation()
        let file = directory.appendingPathComponent("local-storage.json")
        var items: [String: ThunderstormJSON] = [:]
        if method != "localStorage.clear" {
            do {
                let data = try Data(contentsOf: file)
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw StorageError.invalidFile
                }
                items = object.mapValues { ThunderstormJSON(any: $0) }
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                // Only an absent file is an empty store. Corrupt or unreadable
                // contents must never be replaced by an apparent empty store.
            }
        }
        switch method {
        case "localStorage.getItem":
            guard let key = params["key"]?.string else { throw StorageError.missingKey }
            return .object(["exists": .bool(items[key] != nil), "value": items[key] ?? .null])
        case "localStorage.allItems":
            return .object(items)
        case "localStorage.setItem":
            guard let key = params["key"]?.string else { throw StorageError.missingKey }
            items[key] = params["value"]
        case "localStorage.removeItem":
            guard let key = params["key"]?.string else { throw StorageError.missingKey }
            items.removeValue(forKey: key)
        case "localStorage.clear":
            items = [:]
        default:
            throw StorageError.unknownMethod
        }
        let data = try JSONSerialization.data(withJSONObject: items.mapValues(\.foundationValue))
        try Task.checkCancellation()
        try data.write(to: file, options: .atomic)
        return .null
    }

    private enum StorageError: LocalizedError {
        case invalidFile, missingKey, unknownMethod
        var errorDescription: String? {
            switch self {
            case .invalidFile: return String(localized: "The extension's saved storage is not a JSON object.")
            case .missingKey: return String(localized: "The storage request has no key.")
            case .unknownMethod: return String(localized: "Unknown extension storage request.")
            }
        }
    }
}
