import DroppyKit
//
//  ThunderstormQuickActionPanel.swift
//  Droppy
//
//  The preview panel of an AI quick action: a floating glass panel beside
//  the selection that streams the result as it arrives and, for Fix Grammar
//  and Rewrite, marks what changed word by word once it is done.
//
//  Keys: Return puts the result in place of the selection, ⌘C copies it
//  (or the part of it selected in the panel), ⌘R runs the action again, ⌘D
//  shows or hides the marked changes, ⌘. stops it while it works, Escape
//  or ⌘W closes it.
//
//  It never takes the app in front away: it is a non-activating panel, so
//  the app the text came from stays the active app and Return pastes into
//  it. Clicking elsewhere while it works leaves it where it is with the
//  result arriving; nothing is lost until the user closes it.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ThunderstormQuickActionPanelController {
    static let shared = ThunderstormQuickActionPanelController()

    enum Metrics {
        static let size = NSSize(width: 540, height: 300)
        static let minimumSize = NSSize(width: 380, height: 200)
        static let cornerRadius: CGFloat = 24
        static let inset: CGFloat = 16
        static let margin: CGFloat = 10
    }

    private var panel: ThunderstormQuickActionPanel?
    private weak var shownRun: ThunderstormQuickActionRun?
    /// A non-activating panel never holds key appearance on its own, and
    /// without it Liquid Glass draws its flat inactive material.
    private let glassKeyAppearance = GlassKeyAppearanceClaim()

    private init() {}

    var isShowing: Bool { panel?.isVisible == true }

    func isShowing(_ run: ThunderstormQuickActionRun) -> Bool {
        isShowing && shownRun === run
    }

    /// Opens the panel on `run`. `takesKeyboard` false leaves the keyboard
    /// where it is (the user moved on to another app meanwhile).
    func show(_ run: ThunderstormQuickActionRun, takesKeyboard: Bool = true) {
        removePanel()
        shownRun = run

        let root = ThunderstormQuickActionPanelView(run: run)
            .droppyFilledSymbols()
            .droppySurfaceRole(.floating)
        let hostingView = DroppyFixedWindowHostingView(rootView: root)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        // No mask on the container: the glass draws its own rounded shape,
        // and a clipping ancestor cuts off its edge and its highlight.
        let container = DroppyHostingContainerView(hosting: hostingView)
        container.frame = NSRect(origin: .zero, size: Metrics.size)
        container.wantsLayer = true

        let panel = ThunderstormQuickActionPanel(
            contentRect: NSRect(origin: .zero, size: Metrics.size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView, .resizable],
            backing: .buffered,
            defer: false
        )
        panel.contentMinSize = Metrics.minimumSize
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.applyDroppySurfaceRole(.floating)
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = container
        panel.keyHandler = { [weak run] event in
            guard let run else { return false }
            return ThunderstormQuickActionPanelController.handleKey(event, run: run)
        }
        panel.setFrameOrigin(Self.origin(for: Metrics.size, near: run.target.screenRect))
        self.panel = panel

        AppKitMotion.prepareForPresent(panel, initialScale: 0.96)
        if takesKeyboard {
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.orderFrontRegardless()
        }
        glassKeyAppearance.install(on: panel)
        AppKitMotion.animateIn(panel, initialScale: 0.96, duration: 0.2)
    }

    /// Takes the panel down. The run is the runner's to end.
    func close() {
        guard let panel else { return }
        self.panel = nil
        shownRun = nil
        glassKeyAppearance.release()
        AppKitMotion.animateOut(panel, targetScale: 0.97, duration: 0.14) {
            Task { @MainActor in
                panel.orderOut(nil)
                AppKitMotion.resetPresentationState(panel)
                panel.contentView = nil
            }
        }
    }

    private func removePanel() {
        guard let panel else { return }
        self.panel = nil
        shownRun = nil
        glassKeyAppearance.release()
        panel.orderOut(nil)
        panel.contentView = nil
    }

    // MARK: Keys

    private static func handleKey(_ event: NSEvent, run: ThunderstormQuickActionRun) -> Bool {
        let runner = ThunderstormQuickActions.shared
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.keyCode == 53, modifiers.isEmpty {
            runner.dismiss(run)
            return true
        }
        if event.keyCode == 36 || event.keyCode == 76, modifiers.isEmpty {
            if run.isDone {
                Task { @MainActor in await runner.replace(run) }
            }
            return true
        }
        guard modifiers == [.command] else { return false }
        switch key {
        case "c":
            // Text selected in the panel copies the ordinary way.
            if let textView = event.window?.firstResponder as? NSTextView, textView.selectedRange().length > 0 {
                return false
            }
            runner.copy(run)
            return true
        case "r":
            if !run.isWorking { runner.retry(run) }
            return true
        case "d":
            if run.changes != nil { run.showsChanges.toggle() }
            return true
        case ".":
            if run.isWorking { runner.stop() }
            return true
        case "w":
            runner.dismiss(run)
            return true
        default:
            return false
        }
    }

    // MARK: Place

    /// Under the selection when the app says where it is (above it when
    /// there is no room below), else high on the pointer's screen.
    private static func origin(for size: NSSize, near selection: CGRect?) -> NSPoint {
        var screen: NSScreen?
        if let selection {
            for candidate in NSScreen.screens where candidate.frame.intersects(selection) {
                screen = candidate
                break
            }
        }
        guard let visible = (screen ?? CalloutSafeScreens.underMouse(NSEvent.mouseLocation) ?? NSScreen.main)?.visibleFrame else {
            return .zero
        }
        guard let selection else {
            return NSPoint(
                x: (visible.midX - size.width / 2).rounded(),
                y: (visible.maxY - visible.height * 0.18 - size.height).rounded()
            )
        }
        var y = selection.minY - Metrics.margin - size.height
        if y < visible.minY + Metrics.margin {
            y = selection.maxY + Metrics.margin
        }
        y = min(max(y, visible.minY + Metrics.margin), visible.maxY - Metrics.margin - size.height)
        let x = min(max(selection.minX, visible.minX + Metrics.margin), visible.maxX - Metrics.margin - size.width)
        return NSPoint(x: x.rounded(), y: y.rounded())
    }
}

/// Borderless so its glass draws it, non-activating so the app the text
/// came from stays in front, and able to take the keyboard for its keys.
final class ThunderstormQuickActionPanel: NSPanel {
    var keyHandler: ((NSEvent) -> Bool)?

    nonisolated override var canBecomeKey: Bool { true }
    nonisolated override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // Before the text view, which would keep Return and Escape.
        if event.type == .keyDown, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        guard let event = NSApp.currentEvent else { return }
        _ = keyHandler?(event)
    }
}

// MARK: - The view

private struct ThunderstormQuickActionPanelView: View {
    @ObservedObject var run: ThunderstormQuickActionRun

    private typealias Metrics = ThunderstormQuickActionPanelController.Metrics
    private let shape = RoundedRectangle(cornerRadius: ThunderstormQuickActionPanelController.Metrics.cornerRadius, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            resultArea
            footer
        }
        .padding(Metrics.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(shape)
        .background {
            DroppyFloatingSurface(cornerRadius: Metrics.cornerRadius)
        }
        .thunderstormTranslationTask(run.translationQueue)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: run.definition.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            Text(verbatim: run.definition.title)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
            if !run.engineName.isEmpty {
                Text(verbatim: run.engineName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DroppyDialogColors.secondaryText)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .background(Capsule().fill(DroppyDialogColors.buttonFill))
            }
            Spacer(minLength: 8)
            Button {
                ThunderstormQuickActions.shared.dismiss(run)
            } label: {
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

    // MARK: Result

    private var resultArea: some View {
        ThunderstormQuickActionResultText(run: run)
            .overlay(alignment: .center) {
                switch run.phase {
                case .working where run.text.isEmpty:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(verbatim: run.definition.progressTitle)
                            .font(.system(size: 12))
                            .foregroundStyle(DroppyDialogColors.secondaryText)
                    }
                    .allowsHitTesting(false)
                case .failed(let message):
                    VStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text(verbatim: message)
                            .font(.system(size: 12))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(DroppyDialogColors.secondaryText)
                    }
                    .padding(20)
                case .cancelled:
                    Text(verbatim: String(localized: "Stopped"))
                        .font(.system(size: 12))
                        .foregroundStyle(DroppyDialogColors.secondaryText)
                default:
                    EmptyView()
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(DroppyDialogColors.buttonFill)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            footerNote
            Spacer(minLength: 8)
            if run.isWorking {
                capsule(String(localized: "Stop"), keys: ThunderstormQuickActions.stopChordText, prominent: false) {
                    ThunderstormQuickActions.shared.stop()
                }
            } else {
                capsule(String(localized: "Try Again"), keys: "⌘R", prominent: false) {
                    ThunderstormQuickActions.shared.retry(run)
                }
                if run.isDone {
                    capsule(String(localized: "Copy"), keys: "⌘C", prominent: false) {
                        ThunderstormQuickActions.shared.copy(run)
                    }
                    capsule(String(localized: "Replace"), keys: "↵", prominent: true) {
                        Task { @MainActor in await ThunderstormQuickActions.shared.replace(run) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var footerNote: some View {
        if let waiting = run.waitingNote {
            note(waiting, symbol: "arrow.uturn.backward")
        } else if run.changes != nil {
            Button {
                run.showsChanges.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: run.showsChanges ? "eye.slash" : "eye")
                    Text(verbatim: run.showsChanges ? String(localized: "Hide Changes") : String(localized: "Show Changes"))
                    Text(verbatim: "⌘D")
                        .foregroundStyle(DroppyDialogColors.secondaryText)
                }
                .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain)
        } else if let line = run.note {
            note(line, symbol: run.definition.isTranslation ? "translate" : "info.circle")
        }
    }

    private func note(_ text: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(verbatim: text)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(.system(size: 12))
        .foregroundStyle(DroppyDialogColors.secondaryText)
    }

    private func capsule(_ title: String, keys: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: keys)
                    .font(.system(size: 11, weight: .medium))
                    .opacity(0.7)
            }
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(
                Capsule().fill(prominent ? AnyShapeStyle(DroppyDialogColors.primary) : AnyShapeStyle(DroppyDialogColors.buttonFill))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The result text

/// The result in a read-only, selectable text view: appended to as it
/// arrives, then shown with its changes marked when the action marks them.
/// Built with `scrollableTextView()`, whose text view owns its own stack.
private struct ThunderstormQuickActionResultText: NSViewRepresentable {
    @ObservedObject var run: ThunderstormQuickActionRun

    final class Coordinator {
        var shownText = ""
        var showedMarks = false
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            textView.isSelectable = true
            textView.isRichText = true
            textView.drawsBackground = false
            textView.allowsUndo = false
            textView.textContainerInset = NSSize(width: 10, height: 10)
            textView.setAccessibilityLabel(String(localized: "Result"))
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, let storage = textView.textStorage else { return }
        let coordinator = context.coordinator
        let marks = run.showsChanges ? run.changes : nil
        let text = run.text

        if let marks {
            guard !coordinator.showedMarks || coordinator.shownText != text else { return }
            storage.setAttributedString(ThunderstormTextDiff.attributed(marks, font: ThunderstormQuickActionTextStyle.font))
            coordinator.showedMarks = true
            coordinator.shownText = text
            return
        }

        guard coordinator.showedMarks || coordinator.shownText != text else { return }
        let whole = text as NSString
        let shown = coordinator.shownText as NSString
        if !coordinator.showedMarks, shown.length > 0, whole.hasPrefix(coordinator.shownText) {
            // Counted in UTF-16, as the text storage counts.
            storage.append(ThunderstormQuickActionTextStyle.plain(whole.substring(from: shown.length)))
        } else {
            storage.setAttributedString(ThunderstormQuickActionTextStyle.plain(text))
        }
        coordinator.showedMarks = false
        coordinator.shownText = text
        if run.isWorking {
            textView.scrollToEndOfDocument(nil)
        }
    }
}
