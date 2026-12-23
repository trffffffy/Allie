import DroppyKit
//
//  ThunderstormAIProcess.swift
//  Droppy
//
//  A program the AI layer runs and talks to: a command-line AI tool (a
//  prompt in on standard input, the answer read as it is printed) or a
//  local MCP server (JSON messages both ways). It starts in the user's login
//  shell, so the PATH their profile sets (Homebrew, nvm, pyenv…) finds what
//  they installed, the same way Thunderstorm's shell commands start
//  (`ThunderstormShell`). Its output is read off the main thread; its end is
//  reported once.
//

import Darwin
import Foundation

final class ThunderstormAIProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let lock = NSLock()
    private let deliveryLock = NSLock()
    private let inputQueue = DispatchQueue(label: "app.getdroppy.thunderstorm.ai.stdin", qos: .userInitiated)
    private var errorTail = Data()
    private var pendingBytes = Data()
    private var exited = false
    private var terminationRequested = false
    /// The end has read what was left in the pipes (under `deliveryLock`).
    /// A readability callback that was already on its way when the end came
    /// reads nothing after that: a child the program left running can hold
    /// the pipe open, and a read would wait on it.
    private var drained = false

    /// Text as it is printed, decoded across chunk boundaries.
    var onOutput: (@Sendable (String) -> Void)?
    /// The exit status and the last of what it wrote to standard error.
    var onExit: (@Sendable (Int32, String) -> Void)?

    /// `command` runs in the login shell (`$SHELL -l -c`); `arguments`
    /// reach it as "$@", never pasted into its text.
    init(shellCommand command: String, arguments: [String] = [], environment extra: [String: String] = [:], workingDirectory: URL? = nil) {
        process.executableURL = URL(fileURLWithPath: ThunderstormShell.loginShellPath())
        process.arguments = ["-l", "-c", command, "droppy"] + arguments
        var environment = ThunderstormShell.environment()
        for (key, value) in extra { environment[key] = value }
        process.environment = environment
        process.currentDirectoryURL = workingDirectory ?? FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
    }

    var isRunning: Bool { process.isRunning }

    func start() throws {
        guard !shouldTerminate else { throw CancellationError() }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            self.deliveryLock.lock()
            defer { self.deliveryLock.unlock() }
            guard !self.drained else {
                handle.readabilityHandler = nil
                return
            }
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.deliver(data)
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            guard let self else { return }
            self.deliveryLock.lock()
            defer { self.deliveryLock.unlock() }
            guard !self.drained else {
                handle.readabilityHandler = nil
                return
            }
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self.lock.lock()
            self.errorTail.append(data)
            if self.errorTail.count > 8192 { self.errorTail = self.errorTail.suffix(8192) }
            self.lock.unlock()
        }
        process.terminationHandler = { [weak self] process in
            guard let self else { return }
            // What is still in the pipe arrives before the end.
            self.output.fileHandleForReading.readabilityHandler = nil
            self.errors.fileHandleForReading.readabilityHandler = nil
            // An already-running readability callback can still own bytes.
            // Finish only after that delivery and the final pipe drains.
            self.deliveryLock.lock()
            defer { self.deliveryLock.unlock() }
            // Clearing a handler does not recall a callback already queued
            // behind this lock; it finds this and reads nothing.
            self.drained = true
            // Bounded: a child the program left running in the background
            // keeps the pipe open after it exits, and reading to the end
            // would wait on that child forever, and this end with it.
            let rest = Self.drain(self.output.fileHandleForReading)
            if !rest.isEmpty { self.deliver(rest) }
            let finalErrors = Self.drain(self.errors.fileHandleForReading)
            self.lock.lock()
            self.errorTail.append(finalErrors)
            if self.errorTail.count > 8192 { self.errorTail = self.errorTail.suffix(8192) }
            let alreadyExited = self.exited
            self.exited = true
            let tail = String(decoding: self.errorTail, as: UTF8.self)
            self.lock.unlock()
            guard !alreadyExited else { return }
            self.onExit?(process.terminationStatus, tail)
        }
        try process.run()
        // Cancellation can arrive while Process.run is starting the child.
        if shouldTerminate {
            terminate()
            throw CancellationError()
        }
    }

    func write(_ text: String) {
        guard let data = text.data(using: .utf8) else { return }
        do {
            try input.fileHandleForWriting.write(contentsOf: data)
        } catch {
            // It closed its input; its exit says why.
        }
    }

    func closeInput() {
        try? input.fileHandleForWriting.close()
    }

    /// MCP messages keep their order without blocking the connection actor
    /// if the child stops reading. Cancelling an in-flight pipe write stops
    /// that child, since a partially written JSON message cannot be reused.
    func writeAsync(_ text: String) async throws {
        try Task.checkCancellation()
        let data = Data(text.utf8)
        let ownership = ThunderstormAIPipeWrite()
        try await withTaskCancellationHandler {
            try await withOneShotThrowingContinuation { (continuation: OneShotContinuation<Void, any Error>) in
                inputQueue.async { [self] in
                    guard ownership.begin(), !shouldTerminate else {
                        ownership.finish()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    do {
                        try input.fileHandleForWriting.write(contentsOf: data)
                        ownership.finish()
                        continuation.resume(returning: ())
                    } catch {
                        ownership.finish()
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            if ownership.cancel() { self.terminate() }
        }
        try Task.checkCancellation()
    }

    func closeInputAfterWriting() {
        inputQueue.async { self.closeInput() }
    }

    func terminate() {
        lock.lock()
        terminationRequested = true
        lock.unlock()
        // Closing a handle can wait for an in-flight write. Cancellation
        // may come from the main actor, so close it away from that caller.
        DispatchQueue.global().async { self.closeInput() }
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        // The program and everything it started: `npx` and `uvx` run the
        // real server as a child of their own, which a signal to the program
        // alone leaves running with the pipes open. Foundation starts the
        // program as the leader of a process group of its own, and only
        // that group is signalled, never one Droppy is in.
        let group = Self.ownGroup(of: pid)
        if let group {
            killpg(group, SIGTERM)
        } else {
            process.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in
            if let group {
                // Whatever is still in the group (the program, or a child
                // it left behind) goes now.
                if killpg(group, 0) == 0 { killpg(group, SIGKILL) }
            } else if let self, self.process.isRunning {
                kill(pid, SIGKILL)
            }
        }
    }

    /// `pid`'s process group when it leads one of its own, which is never
    /// Droppy's; nil when it shares a group (then only `pid` is signalled).
    private static func ownGroup(of pid: pid_t) -> pid_t? {
        guard pid > 0 else { return nil }
        let group = getpgid(pid)
        guard group == pid, group != getpgrp() else { return nil }
        return group
    }

    private var shouldTerminate: Bool {
        lock.lock()
        defer { lock.unlock() }
        return terminationRequested
    }

    /// What is left in a pipe: read until its end, or until `limit` has
    /// passed with the pipe still held open. The descriptor stays as it is
    /// (blocking): `poll` says when a read cannot wait, so this never does.
    private static func drain(_ handle: FileHandle, limit: TimeInterval = 0.5) -> Data {
        let descriptor = handle.fileDescriptor
        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: 65_536)
        let deadline = Date().addingTimeInterval(limit)
        while collected.count < 16 * 1024 * 1024 {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { break }
            var request = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&request, 1, Int32(max(1, (remaining * 1000).rounded(.up))))
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            // Nothing more came before the deadline.
            guard ready > 0, request.revents & Int16(POLLIN | POLLHUP) != 0 else { break }
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                collected.append(contentsOf: buffer[0..<count])
            } else if count == 0 || errno != EINTR {
                // The end of the pipe, or an error.
                break
            }
        }
        return collected
    }

    /// UTF-8 split across two reads waits for its other half.
    private func deliver(_ data: Data) {
        lock.lock()
        pendingBytes.append(data)
        var valid = pendingBytes.count
        while valid > 0, String(data: pendingBytes.prefix(valid), encoding: .utf8) == nil, pendingBytes.count - valid < 4 {
            valid -= 1
        }
        let text: String
        if valid == 0 {
            text = ""
        } else {
            text = String(decoding: pendingBytes.prefix(valid), as: UTF8.self)
            pendingBytes = Data(pendingBytes.dropFirst(valid))
        }
        lock.unlock()
        if !text.isEmpty { onOutput?(text) }
    }
}

/// Cancellation before a queued write skips it; only a write already inside
/// the pipe needs the child stopped. A completed write no longer owns it.
private final class ThunderstormAIPipeWrite: @unchecked Sendable {
    private enum State { case queued, writing, finished, cancelled }
    private let lock = NSLock()
    private var state = State.queued

    func begin() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state == .queued else { return false }
        state = .writing
        return true
    }

    func finish() {
        lock.lock()
        state = .finished
        lock.unlock()
    }

    /// Whether cancellation must unblock an in-flight system write.
    func cancel() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let mustStop = state == .writing
        if state != .finished { state = .cancelled }
        return mustStop
    }
}
