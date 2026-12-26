import DroppyKit
//
//  ThunderstormCommandOutputWindow.swift
//  Droppy
//
//  The output window of a shell or script command: a floating Liquid Glass
//  panel, one per run, that shows
//
//  - the command (its own text, or a script's file name; never the values
//    typed for it),
//  - its output as it streams, in colour, with progress lines rewritten in
//    place, following the end until the user scrolls up and again once they
//    scroll back down (or press the arrow that appears meanwhile),
//  - how long it has run, then how it ended,
//  - Stop while it runs, which becomes Run Again; Copy All; and Add to File
//    Tray for the files its output names.
//
//  Escape or ⌘W closes the window; the command keeps running and its row
//  in the launcher still offers Show Output and Stop. ⌘. stops it, ⌘R runs
//  it again.
//

import AppKit
import Combine
import SwiftUI

@MainActor
enum ThunderstormCommandOutputWindows {
    enum Metrics {
        static let size = NSSize(width: 680, height: 440)
        static let minimumSize = NSSize(width: 440, height: 260)
        static let cornerRadius: CGFloat = 26
        static let inset: CGFloat = 18
        static let cascade: CGFloat = 26
    }

    private static var panels: [UUID: ThunderstormCommandOutputPanel] = [:]

    /// Opens `run`'s window, or brings it forward.
    static func show(_ run: ThunderstormCommandRun) {
        if let panel = panels[run.id] {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let root = ThunderstormCommandOutputView(
            run: run,
            onClose: { ThunderstormCommandOutputWindows.close(runID: run.id) }
        )
        .droppyFilledSymbols()
        .droppySurfaceRole(.floating)

        let hostingView = DroppyFixedWindowHostingView(rootView: root)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        let container = DroppyHostingContainerView(hosting: hostingView)
        container.frame = NSRect(origin: .zero, size: Metrics.size)
        container.wantsLayer = true

        let panel = ThunderstormCommandOutputPanel(
            contentRect: NSRect(origin: .zero, size: Metrics.size),
            styleMask: [.borderless, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.contentMinSize = Metrics.minimumSize
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.applyDroppySurfaceRole(.floating)
        panel.contentView = container
        panel.onEscape = { ThunderstormCommandOutputWindows.close(runID: run.id) }
        panel.onStop = { [weak run] in run?.stop() }
        panel.onRunAgain = { [weak run] in
            guard let run else { return }
            ThunderstormCommandRunner.runAgain(run)
        }
        panel.setFrameOrigin(origin(for: Metrics.size))
        panels[run.id] = panel

        AppKitMotion.prepareForPresent(panel, initialScale: 0.96)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        AppKitMotion.animateIn(panel, initialScale: 0.96, duration: 0.22)
    }

    static func isShowing(_ run: ThunderstormCommandRun) -> Bool {
        panels[run.id]?.isVisible == true
    }

    static func close(runID: UUID) {
        guard let panel = panels[runID] else { return }
        panels[runID] = nil
        AppKitMotion.animateOut(panel, targetScale: 0.97, duration: 0.14) {
            Task { @MainActor in
                panel.orderOut(nil)
                AppKitMotion.resetPresentationState(panel)
                panel.contentView = nil
            }
        }
    }

    /// A little above the middle of the pointer's screen, each further
    /// window a step down and right of the last.
    private static func origin(for size: NSSize) -> NSPoint {
        let screen = CalloutSafeScreens.underMouse(NSEvent.mouseLocation) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return .zero }
        let step = CGFloat(panels.count % 6) * Metrics.cascade
        return NSPoint(
            x: (visible.midX - size.width / 2 + step).rounded(),
            y: (visible.midY - size.height / 2 + visible.height * 0.06 - step).rounded()
        )
    }
}

/// Borderless so its own glass draws it, able to become key so its keys
/// work, and resizable from its edges.
final class ThunderstormCommandOutputPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onStop: (() -> Void)?
    var onRunAgain: (() -> Void)?

    nonisolated override var canBecomeKey: Bool { true }
    nonisolated override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            // Before the text view, which would keep Escape for itself. With
            // the find bar open (⌘F), Escape closes the find bar instead, as
            // in any text view; the next one closes the window.
            if event.keyCode == 53, modifiers.isEmpty {
                if let scrollView = scrollViewShowingFindBar(),
                   let textView = scrollView.documentView as? NSTextView {
                    // The find bar's own Done, from its field or the text,
                    // and the keyboard back to the output.
                    let hide = NSMenuItem()
                    hide.tag = NSTextFinder.Action.hideFindInterface.rawValue
                    textView.performTextFinderAction(hide)
                    _ = makeFirstResponder(textView)
                    return
                }
                onEscape?()
                return
            }
            if modifiers == [.command] {
                switch key {
                case "w":
                    onEscape?()
                    return
                case ".":
                    onStop?()
                    return
                case "r":
                    onRunAgain?()
                    return
                default:
                    break
                }
            }
        }
        super.sendEvent(event)
    }

    /// The output's scroll view while its find bar is showing.
    private func scrollViewShowingFindBar() -> NSScrollView? {
        guard let contentView else { return nil }
        return Self.scrollViewShowingFindBar(in: contentView)
    }

    private static func scrollViewShowingFindBar(in view: NSView) -> NSScrollView? {
        if let scrollView = view as? NSScrollView, scrollView.isFindBarVisible { return scrollView }
        for subview in view.subviews {
            if let found = scrollViewShowingFindBar(in: subview) { return found }
        }
        return nil
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

// MARK: - The view

private struct ThunderstormCommandOutputView: View {
    @ObservedObject var run: ThunderstormCommandRun
    let onClose: () -> Void

    @State private var isFollowing = true
    @State private var scrollToEndRequest = 0
    @State private var copied = false

    private typealias Metrics = ThunderstormCommandOutputWindows.Metrics
    private let shape = RoundedRectangle(cornerRadius: ThunderstormCommandOutputWindows.Metrics.cornerRadius, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            outputArea
            footer
        }
        .padding(Metrics.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .background {
            DroppyFloatingSurface(cornerRadius: Metrics.cornerRadius)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: run.invocation.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: run.invocation.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(verbatim: run.invocation.displayCommand)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DroppyDialogColors.secondaryText)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            ThunderstormCommandStatusLabel(run: run)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(DroppyDialogColors.buttonFill))
            }
            .buttonStyle(.plain)
            .help(String(localized: "Close"))
            .accessibilityLabel(Text(verbatim: String(localized: "Close")))
        }
    }

    // MARK: Output

    private var outputArea: some View {
        ZStack(alignment: .bottomTrailing) {
            ThunderstormCommandOutputText(
                run: run,
                isFollowing: $isFollowing,
                scrollToEndRequest: scrollToEndRequest
            )
            .overlay(alignment: .center) {
                if !run.hasOutput {
                    Text(verbatim: run.isRunning
                        ? String(localized: "Waiting for output…")
                        : String(localized: "No output"))
                        .font(.system(size: 12))
                        .foregroundStyle(DroppyDialogColors.secondaryText)
                        .allowsHitTesting(false)
                }
            }
            if !isFollowing {
                Button {
                    scrollToEndRequest += 1
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 11, weight: .bold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.regularMaterial))
                }
                .buttonStyle(.plain)
                .padding(10)
                .help(String(localized: "Scroll to the end"))
                .accessibilityLabel(Text(verbatim: String(localized: "Scroll to the end")))
                .transition(.opacity)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DroppyDialogColors.buttonFill)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeOut(duration: 0.15), value: isFollowing)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if run.isTrimmed {
                Text(verbatim: String(localized: "Showing the last 256 KB"))
                    .font(.system(size: 11))
                    .foregroundStyle(DroppyDialogColors.secondaryText)
            }
            Spacer(minLength: 8)
            capsule(copied ? String(localized: "Copied") : String(localized: "Copy All"), isEnabled: run.hasOutput) {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(run.outputText, forType: .string)
                HapticFeedback.copy()
                copied = true
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.4))
                    copied = false
                }
            }
            if !run.outputFiles.isEmpty {
                capsule(String(localized: "Add to File Tray"), isEnabled: true) {
                    DroppyState.shared.addItems(from: run.outputFiles)
                    HapticFeedback.select()
                }
                .help(run.outputFiles.map(\.lastPathComponent).joined(separator: ", "))
            }
            if run.isRunning {
                capsule(String(localized: "Stop"), isEnabled: true, prominent: true) {
                    run.stop()
                }
            } else {
                capsule(String(localized: "Run Again"), isEnabled: true, prominent: true) {
                    ThunderstormCommandRunner.runAgain(run)
                }
            }
        }
    }

    private func capsule(
        _ title: String,
        isEnabled: Bool,
        prominent: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(prominent ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(
                    Capsule().fill(prominent ? AnyShapeStyle(DroppyDialogColors.primary) : AnyShapeStyle(DroppyDialogColors.buttonFill))
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

/// Running with its time, then how it ended.
private struct ThunderstormCommandStatusLabel: View {
    @ObservedObject var run: ThunderstormCommandRun

    var body: some View {
        HStack(spacing: 6) {
            switch run.phase {
            case .running:
                ProgressView()
                    .controlSize(.mini)
                Self.elapsedTimeline(since: run.startedAt)
            case .finished(let exit):
                Image(systemName: symbol(for: exit))
                    .foregroundStyle(tint(for: exit))
                Text(verbatim: title(for: exit))
                if let endedAt = run.endedAt {
                    Text(verbatim: Self.elapsed(from: run.startedAt, to: endedAt))
                        .monospacedDigit()
                        .foregroundStyle(DroppyDialogColors.secondaryText)
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(Capsule().fill(DroppyDialogColors.buttonFill))
        .accessibilityElement(children: .combine)
    }

    private func title(for exit: ThunderstormCommandExit) -> String {
        if run.wasStopped { return String(localized: "Stopped") }
        switch exit {
        case .exited(0): return String(localized: "Finished")
        case .exited(let code): return String(localized: "Exit code \(Int(code))")
        case .signaled(let signal): return String(localized: "Ended by signal \(Int(signal))")
        case .failedToStart: return String(localized: "Could not start")
        }
    }

    private func symbol(for exit: ThunderstormCommandExit) -> String {
        if run.wasStopped { return "stop.circle.fill" }
        return exit.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill"
    }

    private func tint(for exit: ThunderstormCommandExit) -> Color {
        if run.wasStopped { return .secondary }
        return exit.succeeded ? .green : .red
    }

    static func elapsed(from start: Date, to end: Date) -> String {
        let seconds = max(0, Int(end.timeIntervalSince(start)))
        let duration = Duration.seconds(seconds)
        return seconds >= 3600
            ? duration.formatted(.time(pattern: .hourMinuteSecond))
            : duration.formatted(.time(pattern: .minuteSecond))
    }

    /// The running time, once a second. Built in a `nonisolated` factory: a
    /// TimelineView closure written inline in a body inherits the main actor,
    /// and the compiler puts a dynamic executor check in it that SwiftUI can
    /// run where no executor is set up (the macOS 27 crash class,
    /// `executor_check_hoist_contract`). The closure only builds a leaf.
    nonisolated private static func elapsedTimeline(since start: Date) -> some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            ThunderstormCommandElapsedLeaf(start: start, date: context.date)
        }
    }
}

/// One second of a running command's time
/// (`ThunderstormCommandStatusLabel.elapsedTimeline`), drawn in an ordinary
/// body pass rather than inside the timeline's closure.
private struct ThunderstormCommandElapsedLeaf: View {
    let start: Date
    let date: Date

    /// Explicitly `nonisolated`: the implicit memberwise initialiser would
    /// bring the executor check back into the timeline's closure.
    nonisolated init(start: Date, date: Date) {
        self.start = start
        self.date = date
    }

    var body: some View {
        Text(verbatim: ThunderstormCommandStatusLabel.elapsed(from: start, to: date))
            .monospacedDigit()
    }
}

// MARK: - The output text

/// The run's output in a read-only text view whose TextKit stack is built
/// around the run's own text storage, so output lands as it is read and
/// nothing is copied. The view retains that storage (the root of its stack)
/// for as long as it lives; AppKit's links up the stack are weak.
private struct ThunderstormCommandOutputText: NSViewRepresentable {
    let run: ThunderstormCommandRun
    @Binding var isFollowing: Bool
    let scrollToEndRequest: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(isFollowing: $isFollowing)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let storage = run.output
        let layoutManager = NSLayoutManager()
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = ThunderstormCommandOutputTextView(frame: .zero, textContainer: container)
        textView.adoptTextKitStackRoot(storage)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.drawsBackground = false
        textView.allowsUndo = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.typingAttributes = ThunderstormTerminalRendering.baseAttributes

        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = textView
        scrollView.contentView.postsBoundsChangedNotifications = true

        context.coordinator.attach(
            scrollView: scrollView,
            textView: textView,
            layoutManager: layoutManager,
            storage: storage,
            changes: run.outputChanged
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.isFollowingBinding = $isFollowing
        if context.coordinator.lastScrollRequest != scrollToEndRequest {
            context.coordinator.lastScrollRequest = scrollToEndRequest
            context.coordinator.follow()
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    @MainActor
    final class Coordinator {
        var isFollowingBinding: Binding<Bool>
        var lastScrollRequest = 0

        private weak var scrollView: NSScrollView?
        private weak var textView: NSTextView?
        private var layoutManager: NSLayoutManager?
        private var storage: NSTextStorage?
        private var changesSubscription: AnyCancellable?
        private var boundsObserver: NSObjectProtocol?
        private var isFollowing = true
        private var isScrollingItself = false

        init(isFollowing: Binding<Bool>) {
            isFollowingBinding = isFollowing
        }

        func attach(
            scrollView: NSScrollView,
            textView: NSTextView,
            layoutManager: NSLayoutManager,
            storage: NSTextStorage,
            changes: PassthroughSubject<Void, Never>
        ) {
            self.scrollView = scrollView
            self.textView = textView
            self.layoutManager = layoutManager
            self.storage = storage
            changesSubscription = changes.sink { [weak self] _ in
                self?.outputChanged()
            }
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self] _ in
                withMainThreadIsolation { self?.boundsChanged() }
            }
            MainThreadDispatch.async { [weak self] in
                self?.scrollToEnd()
            }
        }

        func detach() {
            changesSubscription = nil
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
            boundsObserver = nil
            if let layoutManager, let storage {
                storage.removeLayoutManager(layoutManager)
            }
            layoutManager = nil
            storage = nil
        }

        /// Back to following the end (the arrow button).
        func follow() {
            setFollowing(true)
            scrollToEnd()
        }

        private func outputChanged() {
            guard isFollowing else { return }
            scrollToEnd()
        }

        private func scrollToEnd() {
            guard let textView, let storage else { return }
            isScrollingItself = true
            textView.scrollRangeToVisible(NSRange(location: storage.length, length: 0))
            isScrollingItself = false
        }

        /// The user scrolled: following stops above the end and starts
        /// again at it.
        private func boundsChanged() {
            guard !isScrollingItself, let scrollView, let documentView = scrollView.documentView else { return }
            let visible = scrollView.contentView.bounds
            let atEnd = visible.maxY >= documentView.frame.height - 24
            setFollowing(atEnd)
        }

        private func setFollowing(_ following: Bool) {
            guard isFollowing != following else { return }
            isFollowing = following
            // Never during the view update that may have caused it.
            MainThreadDispatch.async { [weak self] in
                self?.isFollowingBinding.wrappedValue = following
            }
        }
    }
}

/// Read-only output text. Holds the run's text storage, the root of the
/// TextKit stack it was built from.
private final class ThunderstormCommandOutputTextView: NSTextView {
    private var retainedTextKitRoot: NSTextStorage?

    func adoptTextKitStackRoot(_ storage: NSTextStorage) {
        retainedTextKitRoot = storage
    }
}

// MARK: - On a launcher row

/// A launcher row's trailing label while its command runs, in place of
/// "Command".
struct ThunderstormCommandRunningLabel: View {
    var body: some View {
        HStack(spacing: ThunderstormStyle.Gap.tight) {
            ProgressView()
                .controlSize(.mini)
            Text(verbatim: String(localized: "Running…"))
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}
