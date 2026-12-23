import DroppyKit
//
//  ThunderstormShellRunner.swift
//  Droppy
//
//  How Thunderstorm runs a shell command or a script command, start to end:
//
//  - In the user's login shell (`$SHELL -l -c`), so PATH and the rest come
//    from their profile the way Terminal sets them, and, when Settings says
//    so, with the interactive setup too (`-i`: aliases and tools a `.zshrc`
//    adds). Typed values reach the shell as positional parameters ($1, $2,
//    $3), never pasted into the command's text.
//  - In a session of its own, so Stop ends the command and everything it
//    started, and nothing the user runs can signal Droppy.
//  - With no time limit. It keeps running when the launcher closes, its row
//    shows that it runs, and quitting Droppy stops it.
//  - Its output is read off the main thread as a terminal reads it
//    (`ThunderstormTerminalBuffer`), coalesced to at most twenty updates a
//    second, and kept to the last 256 KB.
//  - The end is shown the way the command asked: in the output window, as
//    the last line in a pill, or as its row's subtitle. A failure the user
//    has not seen yet opens a glass dialog with the last 8 KB of output;
//    "command not found" with the interactive setup off offers to turn it
//    on and try again.
//
//  The text of a command and the values typed for it are never logged.
//

import AppKit
import Combine
import Darwin
import Foundation

// MARK: - Settings

/// Shell commands are off until the user turns them on (Settings,
/// Thunderstorm, Scripts and notes). A library backup never turns them on.
@MainActor
final class ThunderstormShellSettings: ObservableObject {
    static let shared = ThunderstormShellSettings()

    /// Custom commands, "Create Shell Command" and the Shell fallback.
    static let allowsShellCommandsKey = "thunderstormShellCommandsAllowed"
    /// `-i`: the shell's interactive setup as well as its login profile.
    static let loadsInteractiveSetupKey = "thunderstormShellLoadsInteractiveSetup"

    @Published private(set) var allowsShellCommands: Bool
    @Published var loadsInteractiveSetup: Bool {
        didSet { UserDefaults.standard.set(loadsInteractiveSetup, forKey: Self.loadsInteractiveSetupKey) }
    }

    private init() {
        let defaults = UserDefaults.standard
        allowsShellCommands = defaults.bool(forKey: Self.allowsShellCommandsKey)
        loadsInteractiveSetup = defaults.bool(forKey: Self.loadsInteractiveSetupKey)
    }

    func setAllowsShellCommands(_ allowed: Bool) {
        guard allowsShellCommands != allowed else { return }
        allowsShellCommands = allowed
        UserDefaults.standard.set(allowed, forKey: Self.allowsShellCommandsKey)
        // The custom commands come and go with the switch.
        ThunderstormLibrary.notifyChanged()
    }

    /// Asks before turning shell commands on; turning them off asks nothing.
    func requestAllowsShellCommands(_ allowed: Bool) {
        guard allowed else {
            setAllowsShellCommands(false)
            return
        }
        Task { @MainActor in
            let confirmed = await DroppyNativeAlert.confirm(
                title: String(localized: "Allow shell commands?"),
                message: String(localized: "Commands you add run in your login shell with your account's access. Only add commands you trust."),
                actionButtonTitle: String(localized: "Allow"),
                style: .warning,
                symbol: "terminal"
            )
            if confirmed { self.setAllowsShellCommands(true) }
        }
    }
}

// MARK: - What to run

/// The way a run's end is shown.
enum ThunderstormCommandPresentation: Sendable, Equatable {
    /// The output window opens as the command starts.
    case outputWindow
    /// The last line printed, in a pill. With nothing printed, a pill that
    /// says it finished when `confirmsSuccess`, otherwise nothing.
    case lastLine(confirmsSuccess: Bool)
    /// The first line printed becomes the row's subtitle (an inline script).
    /// `announces`: also in a pill, for a run the user started.
    case inline(announces: Bool)
}

/// One command to run: what, where, with which values, and how its end is
/// shown. Typed values travel as positional parameters only.
struct ThunderstormCommandInvocation: Sendable {
    /// The launcher command it runs ("script:…", "shell:…"), for its row's
    /// running indicator and subtitle; nil for text typed into the Shell
    /// fallback.
    var commandID: String?
    var title: String
    /// What the output window shows as the command: a command's own text or
    /// a script's file name. Never the values typed for it.
    var displayCommand: String
    var symbolName: String
    /// The shell script after `-c`.
    var body: String
    /// `$0`, then `$1`, `$2`, `$3`.
    var positional: [String]
    var workingDirectory: URL
    var presentation: ThunderstormCommandPresentation
    /// A refresh the user did not start (an inline script's schedule): its
    /// row does not show it as running.
    var isBackground = false
}

/// How a run ended.
enum ThunderstormCommandExit: Sendable, Equatable {
    case exited(Int32)
    case signaled(Int32)
    case failedToStart(String)

    var succeeded: Bool { self == .exited(0) }

    /// What the shell would say in `$?`.
    var status: Int32 {
        switch self {
        case .exited(let code): return code
        case .signaled(let signal): return 128 + signal
        case .failedToStart: return -1
        }
    }
}

// MARK: - The shell

enum ThunderstormShell {
    /// Shells that take `-l -c script name args…` the POSIX way.
    private static let posixShells: Set<String> = ["zsh", "bash", "sh", "dash", "ksh", "mksh"]

    /// The user's login shell, when it reads positional parameters the
    /// POSIX way; zsh (the Mac's default) otherwise.
    static func loginShellPath() -> String {
        let fileManager = FileManager.default
        var candidates: [String] = []
        if let entry = getpwuid(getuid()), let shell = entry.pointee.pw_shell {
            candidates.append(String(cString: shell))
        }
        if let shell = ProcessInfo.processInfo.environment["SHELL"] {
            candidates.append(shell)
        }
        for candidate in candidates
        where posixShells.contains((candidate as NSString).lastPathComponent) && fileManager.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return "/bin/zsh"
    }

    /// `text` as one shell word.
    static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Droppy's environment for a command, without what only describes
    /// Droppy's own launch, and with the usual Homebrew folders on PATH for
    /// a profile that does not add them (the login profile still decides
    /// the order).
    static func environment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        for key in ["_", "SHLVL", "PWD", "OLDPWD", "XPC_SERVICE_NAME", "__CFBundleIdentifier",
                    "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "TERM_SESSION_ID", "ITERM_SESSION_ID"] {
            environment.removeValue(forKey: key)
        }
        var path = (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        for extra in ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin"] where !path.contains(extra) {
            path.append(extra)
        }
        environment["PATH"] = path.joined(separator: ":")
        environment["TERM"] = "xterm-256color"
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        return environment
    }
}

// MARK: - A batch of output, for the main actor

/// What arrived since the last batch, drawn already. Crosses from the
/// reading queue to the main actor once and is only read there.
struct ThunderstormTerminalBatch: @unchecked Sendable {
    var clears = false
    /// Lines that ended, each with its line break.
    var committed = NSAttributedString()
    /// The line still being written, when it changed.
    var current: NSAttributedString?
    /// Older lines were dropped to stay under the limit.
    var trimmed = false
    /// The first line the command printed, once known.
    var firstLine: String?
    /// The run's end, on its last batch.
    var exit: ThunderstormCommandExit?
}

// MARK: - The process

/// One spawned command. Everything but `start` and `stop` happens on its
/// own serial queue; output reaches the main actor through `onBatch`.
final class ThunderstormCommandProcess: @unchecked Sendable {
    /// Kept in the window and handed over at most this often.
    static let batchInterval: TimeInterval = 0.05
    /// The most output a batch carries (the window keeps the same).
    static let outputLimit = 262_144

    private let queue = DispatchQueue(label: "app.droppy.thunderstorm.command", qos: .userInitiated)
    private let onBatch: @MainActor @Sendable (ThunderstormTerminalBatch) -> Void
    private let terminal = ThunderstormTerminalBuffer()

    private var pid: pid_t = 0
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
    private var exitResult: ThunderstormCommandExit?
    private var reachedEnd = false
    private var isFinished = false
    private var pending = ThunderstormTerminalUpdate()
    private var pendingTrimmed = false
    private var flushScheduled = false
    private var firstLine: String?
    private var firstLineSent = false

    init(onBatch: @escaping @MainActor @Sendable (ThunderstormTerminalBatch) -> Void) {
        self.onBatch = onBatch
    }

    /// Spawns `executable` with `arguments` (argv[0] included) off the main
    /// thread. A spawn that fails ends the run with `.failedToStart`.
    func start(executable: String, arguments: [String], environment: [String: String]) {
        queue.async { [self] in
            if let failure = spawn(executable: executable, arguments: arguments, environment: environment) {
                exitResult = .failedToStart(failure)
                reachedEnd = true
                finish()
            }
        }
    }

    /// Ends the command and everything it started: politely, then for good
    /// after two seconds.
    func stop() {
        queue.async { [self] in
            guard pid > 0, exitResult == nil else { return }
            signalGroup(SIGTERM)
            queue.asyncAfter(deadline: .now() + 2) { [self] in
                guard exitResult == nil else { return }
                signalGroup(SIGKILL)
            }
        }
    }

    /// Droppy is quitting: no time for a second chance.
    func stopNow() {
        queue.sync {
            guard pid > 0, exitResult == nil else { return }
            signalGroup(SIGTERM)
        }
    }

    private func signalGroup(_ signal: Int32) {
        // Its own session made it the leader of its own process group, so
        // the group id is its pid. Until it is reaped the pid cannot be
        // reused, and it is only reaped after `exitResult` is set.
        if killpg(pid, signal) != 0 {
            kill(pid, signal)
        }
    }

    // MARK: Spawning

    private func spawn(executable: String, arguments: [String], environment: [String: String]) -> String? {
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { return String(cString: strerror(errno)) }
        // Never inherited by anything else Droppy starts.
        _ = fcntl(ends[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(ends[1], F_SETFD, FD_CLOEXEC)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        // Nothing to read from: a command that asks for input gets an end
        // of file instead of waiting forever.
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        // Output and errors in one stream, in the order they were written.
        posix_spawn_file_actions_adddup2(&actions, ends[1], 1)
        posix_spawn_file_actions_adddup2(&actions, ends[1], 2)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // A session of its own (so Stop reaches everything it starts, and a
        // signal to Droppy's group never reaches it), default signal
        // handling (Droppy ignores some, and ignoring is inherited), and
        // only the descriptors set up above.
        var defaults = sigset_t()
        sigfillset(&defaults)
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        posix_spawnattr_setsigmask(&attributes, &unblocked)
        let flags = POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
        posix_spawnattr_setflags(&attributes, Int16(flags))

        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
        argv.append(nil)
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") }
        envp.append(nil)
        defer {
            for pointer in argv { free(pointer) }
            for pointer in envp { free(pointer) }
        }

        var spawned: pid_t = 0
        let result = posix_spawn(&spawned, executable, &actions, &attributes, &argv, &envp)
        close(ends[1])
        guard result == 0, spawned > 0 else {
            close(ends[0])
            return String(cString: strerror(result))
        }
        pid = spawned

        let readEnd = ends[0]
        _ = fcntl(readEnd, F_SETFL, fcntl(readEnd, F_GETFL) | O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: readEnd, queue: queue)
        source.setEventHandler { [self] in readAvailable(from: readEnd) }
        source.setCancelHandler { close(readEnd) }
        readSource = source
        source.resume()

        let exitWatch = DispatchSource.makeProcessSource(identifier: spawned, eventMask: .exit, queue: queue)
        exitWatch.setEventHandler { [self] in reap() }
        exitSource = exitWatch
        exitWatch.resume()
        // It may have ended before the watch was armed.
        queue.async { [self] in reap() }
        return nil
    }

    // MARK: Reading

    private func readAvailable(from descriptor: Int32) {
        guard !reachedEnd else { return }
        var buffer = [UInt8](repeating: 0, count: 65_536)
        for _ in 0..<8 {
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            if count > 0 {
                consume(terminal.feed(Data(buffer[0..<count])))
                if count < buffer.count { return }
            } else if count == 0 {
                endOfOutput()
                return
            } else {
                if errno == EAGAIN || errno == EINTR { return }
                endOfOutput()
                return
            }
        }
    }

    private func consume(_ update: ThunderstormTerminalUpdate) {
        guard !update.isEmpty else { return }
        if firstLine == nil, let line = update.committed.first {
            firstLine = line.plainText
        }
        pending.merge(update)
        // Hold no more than the window keeps: a flood of output drops its
        // oldest lines here, before anything is drawn.
        var total = 0
        var keepFrom = pending.committed.count
        while keepFrom > 0 {
            total += pending.committed[keepFrom - 1].plainText.utf16.count + 1
            if total > Self.outputLimit { break }
            keepFrom -= 1
        }
        if keepFrom > 0 {
            pending.committed.removeFirst(keepFrom)
            pendingTrimmed = true
        }
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + Self.batchInterval) { [self] in
            flushScheduled = false
            flush(exit: nil)
        }
    }

    private func flush(exit: ThunderstormCommandExit?) {
        var batch = ThunderstormTerminalBatch()
        batch.clears = pending.clears
        if !pending.committed.isEmpty {
            batch.committed = ThunderstormTerminalRendering.attributedString(for: pending.committed, trailingNewline: true)
        }
        if let current = pending.current {
            batch.current = ThunderstormTerminalRendering.attributedString(for: current)
        }
        batch.trimmed = pendingTrimmed
        if !firstLineSent, let firstLine {
            batch.firstLine = firstLine
            firstLineSent = true
        }
        batch.exit = exit
        pending = ThunderstormTerminalUpdate()
        pendingTrimmed = false
        guard exit != nil || batch.clears || batch.committed.length > 0 || batch.current != nil else { return }
        let deliver = onBatch
        let delivered = batch
        DispatchQueue.main.async {
            withMainThreadIsolation { deliver(delivered) }
        }
    }

    private func endOfOutput() {
        guard !reachedEnd else { return }
        reachedEnd = true
        readSource?.cancel()
        readSource = nil
        if exitResult != nil { finish() }
    }

    // MARK: The end

    private func reap() {
        guard pid > 0, exitResult == nil else { return }
        var status: Int32 = 0
        let result = waitpid(pid, &status, WNOHANG)
        if result == pid {
            let low = status & 0x7F
            if low == 0 {
                exitResult = .exited((status >> 8) & 0xFF)
            } else if low != 0x7F {
                exitResult = .signaled(low)
            } else {
                return
            }
        } else if result == -1, errno == ECHILD {
            exitResult = .exited(0)
        } else {
            return
        }
        if reachedEnd {
            finish()
        } else {
            // Something it started in the background may hold the output
            // open long after it ended; what is still in the pipe is read,
            // then the run ends.
            queue.asyncAfter(deadline: .now() + 0.3) { [self] in
                if !reachedEnd {
                    reachedEnd = true
                    readSource?.cancel()
                    readSource = nil
                }
                finish()
            }
        }
    }

    private func finish() {
        guard !isFinished, let exitResult else { return }
        isFinished = true
        exitSource?.cancel()
        exitSource = nil
        let tail = terminal.finish()
        if !tail.isEmpty { pending.merge(tail) }
        if firstLine == nil, let current = pending.current, !current.isEmpty {
            firstLine = current.plainText
        }
        flush(exit: exitResult)
    }
}

// MARK: - A run

/// One run of a command, for as long as anything shows it: its output (the
/// last 256 KB, as the window draws it), its state, its time.
@MainActor
final class ThunderstormCommandRun: ObservableObject, Identifiable {
    enum Phase: Equatable {
        case running
        case finished(ThunderstormCommandExit)
    }

    let id = UUID()
    let invocation: ThunderstormCommandInvocation

    @Published private(set) var phase: Phase = .running
    @Published private(set) var startedAt = Date()
    @Published private(set) var endedAt: Date?
    /// Older output was dropped to keep the last 256 KB.
    @Published private(set) var isTrimmed = false
    /// The user pressed Stop.
    @Published private(set) var wasStopped = false
    /// Existing files the output named, once it ended.
    @Published private(set) var outputFiles: [URL] = []
    /// Anything was printed (what the window's placeholder waits for).
    @Published private(set) var hasOutput = false

    /// The output, as the window draws it. The root of the window's text
    /// stack: the window's text view retains it as well.
    let output = NSTextStorage()
    /// After each batch of output lands.
    let outputChanged = PassthroughSubject<Void, Never>()

    private(set) var firstLine: String?
    private var currentLineLength = 0
    private var process: ThunderstormCommandProcess?
    private var waiters: [OneShotContinuation<ThunderstormCommandExit, Never>] = []

    init(invocation: ThunderstormCommandInvocation) {
        self.invocation = invocation
    }

    var isRunning: Bool { phase == .running }

    var exit: ThunderstormCommandExit? {
        if case .finished(let exit) = phase { return exit }
        return nil
    }

    // MARK: Running

    func start() {
        phase = .running
        startedAt = Date()
        endedAt = nil
        isTrimmed = false
        wasStopped = false
        outputFiles = []
        firstLine = nil
        currentLineLength = 0
        output.setAttributedString(NSAttributedString())
        hasOutput = false
        outputChanged.send()

        let process = ThunderstormCommandProcess { [weak self] batch in
            self?.apply(batch)
        }
        self.process = process

        let shell = ThunderstormShell.loginShellPath()
        var arguments = [shell, "-l"]
        if ThunderstormShellSettings.shared.loadsInteractiveSetup { arguments.append("-i") }
        let body = "cd -- \(ThunderstormShell.quoted(invocation.workingDirectory.path)) || exit 1\n" + invocation.body
        arguments += ["-c", body]
        arguments += invocation.positional
        process.start(executable: shell, arguments: arguments, environment: ThunderstormShell.environment())
    }

    func stop() {
        guard isRunning else { return }
        wasStopped = true
        process?.stop()
    }

    /// Quitting: stops at once.
    func stopNow() {
        guard isRunning else { return }
        wasStopped = true
        process?.stopNow()
    }

    /// Resumes once, with how the run ended.
    func waitUntilFinished() async -> ThunderstormCommandExit {
        if let exit { return exit }
        return await withOneShotContinuation { continuation in
            self.waiters.append(continuation)
        }
    }

    // MARK: Output

    private func apply(_ batch: ThunderstormTerminalBatch) {
        let changesText = batch.clears || batch.committed.length > 0 || batch.current != nil
        if changesText {
            output.beginEditing()
            if batch.clears {
                output.setAttributedString(NSAttributedString())
                currentLineLength = 0
            }
            // The line being written is the tail; it is replaced whole.
            let tail = NSRange(location: output.length - currentLineLength, length: currentLineLength)
            output.deleteCharacters(in: tail)
            output.append(batch.committed)
            if let current = batch.current {
                output.append(current)
                currentLineLength = current.length
            } else {
                currentLineLength = 0
            }
            trimIfNeeded()
            output.endEditing()
        }
        if batch.trimmed { isTrimmed = true }
        let printed = output.length > 0
        if hasOutput != printed { hasOutput = printed }
        if firstLine == nil, let line = batch.firstLine { firstLine = line }
        if changesText { outputChanged.send() }
        if let exit = batch.exit { finish(exit) }
    }

    private func trimIfNeeded() {
        let limit = ThunderstormCommandProcess.outputLimit
        let excess = output.length - limit
        guard excess > 0 else { return }
        let text = output.string as NSString
        let searchable = max(0, output.length - currentLineLength - excess)
        let newline = text.range(of: "\n", options: [], range: NSRange(location: excess, length: searchable))
        let cut = newline.location == NSNotFound ? excess : newline.location + 1
        output.deleteCharacters(in: NSRange(location: 0, length: min(cut, output.length - currentLineLength)))
        isTrimmed = true
    }

    private func finish(_ exit: ThunderstormCommandExit) {
        guard isRunning else { return }
        process = nil
        endedAt = Date()
        phase = .finished(exit)
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.resume(returning: exit) }
        findOutputFiles()
    }

    /// Everything printed, as plain text.
    var outputText: String { output.string }

    /// The last line that says something.
    var lastLine: String? {
        output.string
            .split(whereSeparator: \.isNewline)
            .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The first line, for an inline row.
    var firstOutputLine: String? {
        let line = (firstLine ?? output.string.split(whereSeparator: \.isNewline).first.map(String.init))?
            .trimmingCharacters(in: .whitespaces)
        guard let line, !line.isEmpty else { return nil }
        return line
    }

    /// About the last `count` bytes, from the start of a line.
    func outputTail(_ count: Int = 8_192) -> String {
        let text = output.string
        guard text.utf8.count > count else { return text }
        var tail = Substring(text.suffix(count))
        if let newline = tail.firstIndex(of: "\n") {
            tail = tail[tail.index(after: newline)...]
        }
        return String(tail)
    }

    // MARK: Files it made

    /// Paths in the output's last 64 KB that are files in the user's own
    /// folders, for "Add to File Tray". Read off the main thread.
    private func findOutputFiles() {
        let text = String(output.string.suffix(65_536))
        guard !text.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            let files = ThunderstormCommandRun.existingFiles(in: text)
            await MainActor.run { self?.outputFiles = files }
        }
    }

    nonisolated private static func existingFiles(in text: String) -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let allowedRoots = [home + "/", "/Volumes/", "/tmp/", "/private/tmp/", "/private/var/folders/"]
        var seen = Set<String>()
        var files: [URL] = []
        let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'`<>|;,()[]{}"))
        for line in text.split(whereSeparator: \.isNewline) {
            for token in line.components(separatedBy: separators) where token.count > 1 {
                var candidate = token
                if candidate.hasPrefix("file://") {
                    candidate = URL(string: candidate)?.path ?? ""
                }
                while let last = candidate.last, ".:".contains(last) { candidate.removeLast() }
                guard candidate.hasPrefix("/") || candidate.hasPrefix("~/") else { continue }
                let path = (candidate as NSString).expandingTildeInPath
                guard seen.insert(path).inserted,
                      allowedRoots.contains(where: { path.hasPrefix($0) }) else { continue }
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
                      !isDirectory.boolValue else { continue }
                files.append(URL(fileURLWithPath: path))
                if files.count >= 20 { return files }
            }
        }
        return files
    }
}

// MARK: - What runs right now

/// The runs in flight, by launcher command, and the output inline scripts
/// show on their rows. Rows observe it: it changes when a run starts or
/// ends and when an inline script refreshes, never on pointer moves.
@MainActor
final class ThunderstormCommandActivity: ObservableObject {
    static let shared = ThunderstormCommandActivity()

    @Published private(set) var runningCommandIDs: [String: Int] = [:]
    @Published private(set) var inlineOutputs: [String: String] = [:]

    private var active: [UUID: ThunderstormCommandRun] = [:]
    /// Scheduled refreshes in flight, which rows do not show.
    private var backgroundCommandIDs: Set<String> = []
    private var latest: [String: ThunderstormCommandRun] = [:]
    private var terminationObserver: NSObjectProtocol?

    private init() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            withMainThreadIsolation {
                ThunderstormCommandActivity.shared.stopAllNow()
            }
        }
    }

    func began(_ run: ThunderstormCommandRun) {
        active[run.id] = run
        guard let commandID = run.invocation.commandID else { return }
        if run.invocation.isBackground {
            backgroundCommandIDs.insert(commandID)
            return
        }
        runningCommandIDs[commandID, default: 0] += 1
        latest[commandID] = run
    }

    func ended(_ run: ThunderstormCommandRun) {
        guard active.removeValue(forKey: run.id) != nil, let commandID = run.invocation.commandID else { return }
        if run.invocation.isBackground {
            backgroundCommandIDs.remove(commandID)
            return
        }
        let remaining = (runningCommandIDs[commandID] ?? 1) - 1
        runningCommandIDs[commandID] = remaining > 0 ? remaining : nil
    }

    func setInlineOutput(_ text: String?, for commandID: String) {
        let trimmed = text.map { String($0.prefix(160)) }
        guard inlineOutputs[commandID] != trimmed else { return }
        inlineOutputs[commandID] = trimmed
    }

    /// The run of `commandID` most recently started, while it runs.
    func runningRun(forCommandID commandID: String) -> ThunderstormCommandRun? {
        guard let run = latest[commandID], run.isRunning else { return nil }
        return run
    }

    /// Whether `commandID` runs right now, a scheduled refresh included.
    func isRunning(commandID: String) -> Bool {
        runningCommandIDs[commandID] != nil || backgroundCommandIDs.contains(commandID)
    }

    // MARK: Rows

    func isRunning(_ result: ThunderstormSearchResult) -> Bool {
        guard !runningCommandIDs.isEmpty, let commandID = result.commandID else { return false }
        return runningCommandIDs[ThunderstormEntryID.baseCommandID(commandID)] != nil
    }

    func inlineOutput(for result: ThunderstormSearchResult) -> String? {
        guard !inlineOutputs.isEmpty, let commandID = result.commandID else { return nil }
        return inlineOutputs[ThunderstormEntryID.baseCommandID(commandID)]
    }

    private func stopAllNow() {
        for run in active.values { run.stopNow() }
    }
}

// MARK: - Starting and ending

@MainActor
enum ThunderstormCommandRunner {
    /// Starts `invocation` and shows its end the way it asks.
    @discardableResult
    static func launch(_ invocation: ThunderstormCommandInvocation) -> ThunderstormCommandRun {
        let run = ThunderstormCommandRun(invocation: invocation)
        if invocation.presentation == .outputWindow {
            ThunderstormCommandOutputWindows.show(run)
        }
        follow(run)
        return run
    }

    /// The output window's Run Again: the same command, the same values,
    /// in the same window.
    static func runAgain(_ run: ThunderstormCommandRun) {
        guard !run.isRunning else { return }
        follow(run)
    }

    private static func follow(_ run: ThunderstormCommandRun) {
        let activity = ThunderstormCommandActivity.shared
        activity.began(run)
        run.start()
        Task { @MainActor in
            let exit = await run.waitUntilFinished()
            activity.ended(run)
            ThunderstormCommandRunner.present(exit, of: run)
        }
    }

    // MARK: The end

    private static func present(_ exit: ThunderstormCommandExit, of run: ThunderstormCommandRun) {
        let invocation = run.invocation
        // Stopped on purpose: nothing to report.
        if run.wasStopped { return }

        if case .inline(let announces) = invocation.presentation {
            if let commandID = invocation.commandID {
                let shown = exit.succeeded
                    ? run.firstOutputLine
                    : String(localized: "Failed with exit code \(Int(exit.status))")
                ThunderstormCommandActivity.shared.setInlineOutput(shown, for: commandID)
            }
            guard announces else { return }
            if exit.succeeded {
                if let line = run.firstOutputLine { announce(line) }
            } else {
                showFailure(of: run, exit: exit)
            }
            return
        }

        let windowShows = ThunderstormCommandOutputWindows.isShowing(run)
        guard exit.succeeded else {
            // The window already says it failed, and shows why.
            if !windowShows { showFailure(of: run, exit: exit) }
            return
        }
        switch invocation.presentation {
        case .outputWindow:
            if !windowShows { announceFinished(run) }
        case .lastLine(let confirmsSuccess):
            if let line = run.lastLine {
                announce(line)
            } else if confirmsSuccess {
                announceFinished(run)
            }
        case .inline:
            break
        }
    }

    /// A line of output in the status pill: in the launcher while it is up,
    /// in the notch once it is not.
    static func announce(_ line: String) {
        let title = line.count > 200 ? String(line.prefix(199)) + "…" : line
        ThunderstormStatus.show(ThunderstormStatusMessage(kind: .success, title: title, customSymbolName: "terminal"))
    }

    private static func announceFinished(_ run: ThunderstormCommandRun) {
        ThunderstormStatus.success(String(localized: "“\(run.invocation.title)” finished"))
    }

    /// The glass dialog for a run that failed out of sight: why, the last
    /// 8 KB of output, a way to copy it, and for "command not found" with
    /// the interactive setup off, a way to turn it on and try again.
    static func showFailure(of run: ThunderstormCommandRun, exit: ThunderstormCommandExit) {
        let invocation = run.invocation
        let output = run.outputTail()
        let suggestsSetup = exit == .exited(127) && !ThunderstormShellSettings.shared.loadsInteractiveSetup

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.droppySymbol = "terminal"
        alert.messageText = String(localized: "“\(invocation.title)” failed")
        var message: String
        switch exit {
        case .exited(let code):
            message = String(localized: "It ended with exit code \(Int(code)).")
        case .signaled(let signal):
            message = String(localized: "It was ended by signal \(Int(signal)).")
        case .failedToStart(let reason):
            message = String(localized: "It could not start: \(reason)")
        }
        if suggestsSetup {
            message += " " + String(localized: "A command it uses was not found. Your shell's interactive setup may add it.")
        }
        alert.informativeText = message
        if !output.isEmpty {
            alert.accessoryView = Self.outputAccessory(output)
        }

        // Return answers the first button; Close takes Escape.
        let retryButton: NSButton? = suggestsSetup
            ? alert.addButton(withTitle: String(localized: "Use Shell Setup and Retry"))
            : nil
        let copyButton: NSButton? = output.isEmpty
            ? nil
            : alert.addButton(withTitle: String(localized: "Copy Output"))
        if retryButton != nil { copyButton?.keyEquivalent = "" }
        let close = alert.addButton(withTitle: String(localized: "Close"))
        if retryButton != nil || copyButton != nil {
            close.keyEquivalent = "\u{1b}"
        }

        DroppyNativeAlert.present(alert, for: nil) { response in
            let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            guard alert.buttons.indices.contains(index) else { return }
            let chosen = alert.buttons[index]
            if chosen === retryButton {
                ThunderstormShellSettings.shared.loadsInteractiveSetup = true
                ThunderstormCommandRunner.launch(invocation)
            } else if chosen === copyButton {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(run.outputText, forType: .string)
                HapticFeedback.copy()
            }
        }
    }

    /// The output, scrolled to its end, in the dialog's accessory slot.
    private static func outputAccessory(_ text: String) -> NSView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.frame = NSRect(x: 0, y: 0, width: 372, height: 150)
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.drawsBackground = false
            textView.textContainerInset = NSSize(width: 4, height: 6)
            textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            textView.textColor = .secondaryLabelColor
            textView.string = text
            textView.scrollToEndOfDocument(nil)
        }
        // The wash is a layer colour, which never re-resolves on its own: the
        // container draws it for the dialog's appearance, and again when that
        // changes, instead of freezing the app's appearance at build time.
        let container = ThunderstormOutputWashView(frame: scrollView.frame)
        scrollView.frame = container.bounds
        scrollView.autoresizingMask = [.width, .height]
        container.addSubview(scrollView)
        return container
    }

    // MARK: Before running

    /// "Run …?" in a glass dialog. True to run.
    static func confirm(title: String, detail: String) async -> Bool {
        await DroppyNativeAlert.confirm(
            title: String(localized: "Run “\(title)”?"),
            message: detail,
            actionButtonTitle: String(localized: "Run"),
            style: .informational,
            symbol: "terminal"
        )
    }

    /// A working folder that does not exist is reported, and nothing runs.
    /// True when it is there.
    static func checkWorkingFolder(_ folder: URL, title: String) -> Bool {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return true
        }
        let path = (folder.path as NSString).abbreviatingWithTildeInPath
        Task { @MainActor in
            await DroppyNativeAlert.showError(
                title: String(localized: "“\(title)” did not run"),
                message: String(localized: "Its working folder is missing: \(path)")
            )
        }
        return false
    }

    /// Shell commands are switched off: say so, with the way to the switch.
    static func reportShellCommandsOff() {
        ThunderstormStatus.failure(String(localized: "Shell commands are off.")) {
            ThunderstormShellCommandSettingsLink.open()
        }
    }
}

/// A rounded, faint ink wash behind the failed command's output in its
/// dialog, re-resolved for the view's own appearance.
private final class ThunderstormOutputWashView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        super.updateLayer()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.06).cgColor
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
