//
//  HarnessPowerUpsPage.swift
//  DroppyKitHarness
//
//  Interactive inspector & live simulator for DroppyKit 1.35.0 Wave 4 authoring
//  power-ups:
//  - File Tray Quick Action orbs (`FileTrayActionProviding`)
//  - Clipboard history custom actions (`ClipboardActionProviding`)
//  - Transform pipeline file operations (`TransformActionProviding`)
//  - Lock Screen card widgets (`LockScreenWidgetProviding`)
//  - Rich HUD progress & action card templates (`DropletHUDProgressTemplate`,
//    `DropletHUDActionCardTemplate`, `DropletHUDProgressHandle`)
//  - Grouped global shortcuts (`ShortcutGroupsProviding` / `ShortcutsProviding`)
//  - iPhone Companion widget feed (`CompanionWidgetProviding`)
//

import AppKit
import SwiftUI
import DroppyKit

struct HarnessPowerUpsPage: View {
    @EnvironmentObject private var session: HarnessSession
    @EnvironmentObject private var recorder: HarnessRecorder

    // File Tray state
    @State private var fileTrayIsFloating = true
    @State private var fileTrayProgress: Double?
    @State private var fileTrayStatus: String?
    @State private var fileTrayOutcome: String?

    // Clipboard state
    @State private var selectedClipboardKind: DropletClipboardItem.Kind = .text
    @State private var sampleClipboardText = "https://getdroppy.app/droplets · DroppyKit 1.35.0"
    @State private var clipboardOutcome: String?

    // Transform state
    @State private var transformProgress: Double?
    @State private var transformStatus: String?
    @State private var transformOutcome: String?

    // Lock Screen widget state
    @State private var lockWidgetDimmed = false

    // HUD template studio state
    @State private var hudDemoProgress: Double = 0.64
    @State private var hudProgressStyle: DropletHUDProgressStyle = .ring
    @State private var activeProgressHandle: DropletHUDProgressHandle?
    @State private var activeProgressHandleStyle: DropletHUDProgressStyle?

    // Companion action feedback
    @State private var companionActionNote: String?

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            DropletSettingsHeroHeader(
                title: "Authoring power-ups",
                subtitle: "File Tray orbs, Clipboard actions, Transform ops, Lock Screen cards, HUD templates, Shortcuts, and iPhone Companion.",
                badge: "DroppyKit 1.35"
            ) { size, radius in
                HarnessCategoryIcon(
                    symbol: "puzzlepiece.extension.fill",
                    tint: .purple,
                    size: size,
                    cornerRadius: radius
                )
            }

            fileTraySection
            clipboardSection
            transformSection
            lockScreenWidgetsSection
            hudTemplatesSection
            shortcutsSection
            companionWidgetSection
        }
    }

    // MARK: - 1. File Tray Quick Actions

    private var fileTraySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "File Tray Quick Actions",
                trailing: (session.droplet is any FileTrayActionProviding) ? "adopted" : nil
            )
            DropletSettingsCard {
                if let provider = session.droplet as? any FileTrayActionProviding {
                    DropletToggleRow(
                        title: "Simulate Floating File Tray",
                        subtitle: "Off simulates dropping onto a Quick Action orb inside the Notch Shelf.",
                        isOn: $fileTrayIsFloating
                    )
                    if provider.fileTrayActions.isEmpty {
                        DropletSettingsDivider()
                        DropletStackedRow(title: "No actions declared") { EmptyView() }
                    } else {
                        ForEach(provider.fileTrayActions) { action in
                            DropletSettingsDivider()
                            let sampleURLs = sampleFileURLs(matching: action.supportedUTTypes)
                            let eligible = provider.canPerformFileTrayAction(action.id, for: sampleURLs)
                            DropletControlRow(
                                title: action.title,
                                infoTip: action.subtitle ?? "UTTypes: \(action.supportedUTTypes.isEmpty ? "Any" : action.supportedUTTypes.joined(separator: ", "))"
                            ) {
                                HStack(spacing: 8) {
                                    HarnessCategoryIcon(
                                        symbol: action.systemImage,
                                        tint: HarnessClearSkyPalette.color(hex: action.tintHex) ?? HarnessClearSkyPalette.ultramarine,
                                        size: 24,
                                        isCircular: true
                                    )
                                    Button("Drop sample") {
                                        let materializedURLs = materializeSampleFiles(matching: action.supportedUTTypes)
                                        runFileTrayAction(provider: provider, action: action, files: materializedURLs)
                                    }
                                    .buttonStyle(DroppyQuietButtonStyle(size: .small))
                                    .disabled(!eligible)
                                }
                            }
                        }
                    }

                    if let progress = fileTrayProgress {
                        DropletSettingsDivider()
                        DropletStackedRow(title: fileTrayStatus ?? "Running Quick Action...") {
                            ProgressView(value: progress)
                        }
                    }

                    if let fileTrayOutcome {
                        DropletSettingsDivider()
                        DropletControlRow(title: "Last outcome") {
                            HarnessPill(text: fileTrayOutcome, tone: .good)
                        }
                    }
                } else {
                    DropletStackedRow(
                        title: "Not adopted",
                        infoTip: "Conform to FileTrayActionProviding and declare capability \"file-tray-actions\" to add Quick Action drop orbs."
                    ) { EmptyView() }
                }
            }
        }
    }

    // MARK: - 2. Clipboard Actions

    private var clipboardSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "Clipboard actions",
                trailing: (session.droplet is any ClipboardActionProviding) ? "adopted" : nil
            )
            DropletSettingsCard {
                if let provider = session.droplet as? any ClipboardActionProviding {
                    let sampleItem = DropletClipboardItem(
                        id: "harness-sample-clip",
                        kind: selectedClipboardKind,
                        text: sampleClipboardText,
                        fileURLs: selectedClipboardKind == .file ? sampleFileURLs(matching: []) : [],
                        sourceAppBundleID: "com.apple.TextEdit",
                        isPinned: false,
                        isFavorite: true
                    )

                    DropletControlRow(title: "Sample item kind") {
                        Picker("Kind", selection: $selectedClipboardKind) {
                            ForEach(DropletClipboardItem.Kind.allCases, id: \.self) { kind in
                                Text(verbatim: kind.rawValue.capitalized).tag(kind)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                    DropletSettingsDivider()
                    DropletStackedRow(title: "Sample text") {
                        TextField("Clipboard text...", text: $sampleClipboardText)
                            .dropletGlassTextField()
                    }

                    ForEach(provider.clipboardActions) { action in
                        DropletSettingsDivider()
                        let allowed = provider.canPerformClipboardAction(action.id, on: sampleItem)
                        DropletControlRow(
                            title: action.title,
                            infoTip: action.shortcutHint.map { "Shortcut: \($0)" }
                        ) {
                            Button("Run") {
                                let runItem = DropletClipboardItem(
                                    id: sampleItem.id,
                                    kind: sampleItem.kind,
                                    text: sampleItem.text,
                                    fileURLs: selectedClipboardKind == .file ? materializeSampleFiles(matching: []) : [],
                                    sourceAppBundleID: sampleItem.sourceAppBundleID,
                                    isPinned: sampleItem.isPinned,
                                    isFavorite: sampleItem.isFavorite
                                )
                                Task { @MainActor in
                                    let outcome = await provider.performClipboardAction(action.id, on: runItem)
                                    clipboardOutcome = describeClipboardOutcome(outcome)
                                }
                            }
                            .buttonStyle(DroppyQuietButtonStyle(size: .small, destructive: action.isDestructive))
                            .disabled(!allowed)
                        }
                    }

                    if let clipboardOutcome {
                        DropletSettingsDivider()
                        DropletControlRow(title: "Last outcome") {
                            HarnessPill(text: clipboardOutcome, tone: .good)
                        }
                    }
                } else {
                    DropletStackedRow(
                        title: "Not adopted",
                        infoTip: "Conform to ClipboardActionProviding and declare capability \"clipboard-actions\" to add custom Clipboard entry actions."
                    ) { EmptyView() }
                }
            }
        }
    }

    // MARK: - 3. Transform Pipeline Actions

    private var transformSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "Transform pipeline",
                trailing: (session.droplet is any TransformActionProviding) ? "adopted" : nil
            )
            DropletSettingsCard {
                if let provider = session.droplet as? any TransformActionProviding {
                    if provider.transformOperations.isEmpty {
                        DropletStackedRow(title: "No transform operations declared") { EmptyView() }
                    } else {
                        ForEach(Array(provider.transformOperations.enumerated()), id: \.element.id) { index, operation in
                            if index > 0 { DropletSettingsDivider() }
                            DropletControlRow(
                                title: operation.title,
                                infoTip: operation.summary + (operation.outputDescription.map { " (Output: \($0))" } ?? "")
                            ) {
                                Button("Run sample") {
                                    runTransformOperation(provider: provider, operation: operation)
                                }
                                .buttonStyle(DroppyQuietButtonStyle(size: .small))
                            }
                        }
                    }

                    if let progress = transformProgress {
                        DropletSettingsDivider()
                        DropletStackedRow(title: transformStatus ?? "Transforming...") {
                            ProgressView(value: progress)
                        }
                    }

                    if let transformOutcome {
                        DropletSettingsDivider()
                        DropletControlRow(title: "Last transform result") {
                            HarnessPill(text: transformOutcome, tone: .good)
                        }
                    }
                } else {
                    DropletStackedRow(
                        title: "Not adopted",
                        infoTip: "Conform to TransformActionProviding and declare capability \"transform-actions\" to add custom file operations."
                    ) { EmptyView() }
                }
            }
        }
    }

    // MARK: - 4. Lock Screen Card Widgets

    private var lockScreenWidgetsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "Lock Screen card widgets",
                trailing: (session.droplet is any LockScreenWidgetProviding) ? "adopted" : nil
            )
            if let provider = session.droplet as? any LockScreenWidgetProviding {
                VStack(spacing: DroppySpacing.md) {
                    DropletSettingsCard {
                        DropletToggleRow(
                            title: "Simulate dimmed / reduced-activity display",
                            subtitle: "Passes isDimmed: true to makeLockScreenWidgetView(_:context:).",
                            isOn: $lockWidgetDimmed
                        )
                    }

                    HarnessLockScreenWidgetStage(
                        provider: provider,
                        isDimmed: lockWidgetDimmed
                    )
                }
            } else {
                DropletSettingsCard {
                    DropletStackedRow(
                        title: "Not adopted",
                        infoTip: "Conform to LockScreenWidgetProviding (capability \"lock-screen\") to contribute compact or rich card widgets to the Lock Screen."
                    ) { EmptyView() }
                }
            }
        }
    }

    // MARK: - 5. HUD Progress & Action Card Templates

    private var hudTemplatesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("HUD progress & action card templates")
            DropletSettingsCard {
                DropletControlRow(title: "Progress style") {
                    Picker("Style", selection: $hudProgressStyle) {
                        Text("Ring").tag(DropletHUDProgressStyle.ring)
                        Text("Linear").tag(DropletHUDProgressStyle.linear)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 160)
                    .onChange(of: hudProgressStyle) { _, _ in
                        guard activeProgressHandle != nil else { return }
                        presentDemoProgressHUD()
                    }
                }
                DropletSettingsDivider()
                DropletSliderRow(
                    title: "Preview progress",
                    value: "\(Int((hudDemoProgress * 100).rounded()))%",
                    binding: $hudDemoProgress,
                    range: 0...1,
                    step: 0.05
                )
                DropletSettingsDivider()
                DropletStackedRow(
                    title: "Preview in harness HUD",
                    infoTip: "Pushes a DropletHUDProgressTemplate or DropletHUDActionCardTemplate through host.hud so you can inspect it live on the HUD page."
                ) {
                    HStack(spacing: 8) {
                        Button("Present progress HUD") {
                            presentDemoProgressHUD()
                        }
                        .buttonStyle(DroppyAccentButtonStyle(size: .small))

                        Button("Present action card") {
                            let template = DropletHUDActionCardTemplate(
                                id: "harness-demo-action",
                                title: "Export complete",
                                message: "Ready to reveal in Finder or copy share link.",
                                systemImage: "checkmark.circle.fill",
                                tint: .green,
                                trailingText: "Done",
                                actions: [
                                    DropletHUDAction(title: "Dismiss", isPrimary: false) {
                                        session.host.hud.dismiss(id: "harness-demo-action")
                                    },
                                    DropletHUDAction(title: "Reveal", isPrimary: true) {
                                        session.host.hud.dismiss(id: "harness-demo-action")
                                    }
                                ]
                            )
                            _ = session.host.hud.present(template.makeRequest(isExpanded: true))
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))

                        Button("Dismiss") {
                            activeProgressHandle?.dismiss()
                            activeProgressHandle = nil
                            activeProgressHandleStyle = nil
                            session.host.hud.dismiss(id: "harness-demo-action")
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                    }
                }
            }
        }
    }

    // MARK: - 6. Grouped Global Shortcuts

    private var shortcutsSection: some View {
        let grouped = (session.droplet as? any ShortcutGroupsProviding)?.shortcutGroups ?? []
        let flatEntries = (session.droplet as? any ShortcutsProviding)?.shortcutEntries ?? []
        let registered = recorder.shortcuts

        // Detect duplicate key chords across entries + registered shortcuts
        var chordCounts: [String: Int] = [:]
        for entry in flatEntries {
            if let shortcut = entry.shortcut() {
                chordCounts[Self.chordKey(shortcut), default: 0] += 1
            }
        }
        for reg in registered {
            if let shortcut = reg.shortcut {
                chordCounts[Self.chordKey(shortcut), default: 0] += 1
            }
        }

        return VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "Grouped global shortcuts",
                trailing: (!grouped.isEmpty || !flatEntries.isEmpty || !registered.isEmpty) ? "\(flatEntries.count + registered.count) binding(s)" : nil
            )
            DropletSettingsCard {
                if grouped.isEmpty && flatEntries.isEmpty && registered.isEmpty {
                    DropletStackedRow(
                        title: "No shortcuts declared",
                        infoTip: "Adopt ShortcutGroupsProviding (or ShortcutsProviding / host.shortcuts.register) to surface hotkeys in Droppy's Shortcuts page."
                    ) { EmptyView() }
                } else {
                    ForEach(Array(flatEntries.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { DropletSettingsDivider() }
                        let current = entry.shortcut()
                        let hasConflict = current.map { (chordCounts[Self.chordKey($0)] ?? 0) > 1 } ?? false
                        DropletControlRow(
                            title: entry.title,
                            infoTip: [entry.group, entry.subtitle].compactMap { $0 }.joined(separator: " · ")
                        ) {
                            HStack(spacing: 6) {
                                if hasConflict {
                                    HarnessPill(text: "Conflict", tone: .warning)
                                }
                                DropletValuePill(
                                    text: entry.displayTitle?() ?? current.map(Self.formatShortcut) ?? "Unbound"
                                )
                                if let reset = entry.reset {
                                    Button("Reset") { reset() }
                                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                                }
                            }
                        }
                    }

                    ForEach(Array(registered.enumerated()), id: \.element.id) { index, item in
                        if index > 0 || !flatEntries.isEmpty { DropletSettingsDivider() }
                        DropletControlRow(
                            title: item.title,
                            infoTip: "Registered via host.shortcuts (id: \(item.id))"
                        ) {
                            HStack(spacing: 6) {
                                DropletValuePill(text: item.shortcut.map(Self.formatShortcut) ?? "Unbound")
                                Button("Trigger") {
                                    item.handler()
                                }
                                .buttonStyle(DroppyQuietButtonStyle(size: .small))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 7. iPhone Companion Widget Feed

    private var companionWidgetSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "iPhone Companion widget",
                trailing: (session.droplet is any CompanionWidgetProviding) ? "adopted" : nil
            )
            if let provider = session.droplet as? any CompanionWidgetProviding {
                HarnessStageFrame(caption: "Live Droppy for iPhone widget snapshot preview over DroppySyncKit") {
                    if let snapshot = session.companionWidgetSnapshot {
                        companionCardPreview(snapshot: snapshot, provider: provider)
                    } else {
                        Text(verbatim: "companionWidgetSnapshot is publishing nil.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    }
                }
            } else {
                DropletSettingsCard {
                    DropletStackedRow(
                        title: "Not adopted",
                        infoTip: "Conform to CompanionWidgetProviding and declare capability \"companion-widgets\" to publish a live card to Droppy for iPhone."
                    ) { EmptyView() }
                }
            }
        }
    }

    private func companionCardPreview(
        snapshot: DropletCompanionWidgetSnapshot,
        provider: any CompanionWidgetProviding
    ) -> some View {
        let accent = HarnessClearSkyPalette.color(hex: snapshot.accentHex) ?? HarnessClearSkyPalette.ultramarine

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HarnessCategoryIcon(
                    symbol: snapshot.systemImage,
                    tint: accent,
                    size: 32,
                    isCircular: true
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: snapshot.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    if let subtitle = snapshot.subtitle, !subtitle.isEmpty {
                        Text(verbatim: subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    }
                }
                Spacer(minLength: 0)
                Text(verbatim: snapshot.value)
                    .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
            }

            if let progress = snapshot.progress {
                GeometryReader { proxy in
                    let capsule = Capsule(style: .continuous)
                    ZStack(alignment: .leading) {
                        capsule.fill(AdaptiveColors.overlayAuto(0.12))
                        capsule
                            .fill(accent)
                            .frame(width: max(6, proxy.size.width * CGFloat(progress)))
                    }
                }
                .frame(height: 6)
            }

            if !snapshot.actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(snapshot.actions) { action in
                        Button {
                            Task { @MainActor in
                                await provider.performCompanionWidgetAction(action.id)
                                companionActionNote = "Invoked \"\(action.title)\""
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: action.systemImage)
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(verbatim: action.title)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small, destructive: action.isDestructive))
                    }
                }
            }

            if let companionActionNote {
                Text(verbatim: companionActionNote)
                    .font(.system(size: 11))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            }
        }
        .padding(16)
        .frame(width: 340, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(HarnessClearSkyPalette.cardFill)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 14, x: 0, y: 6)
    }

    // MARK: - Helpers

    private func presentDemoProgressHUD() {
        let handle: DropletHUDProgressHandle
        if let existing = activeProgressHandle, activeProgressHandleStyle == hudProgressStyle {
            handle = existing
        } else {
            handle = DropletHUDProgressHandle(
                id: "harness-demo-progress",
                hudService: session.host.hud,
                title: session.manifest?.name ?? "Uploading assets",
                systemImage: "arrow.up.circle.fill",
                style: hudProgressStyle,
                tint: HarnessClearSkyPalette.ultramarine
            )
            activeProgressHandle = handle
            activeProgressHandleStyle = hudProgressStyle
        }
        handle.update(
            progress: hudDemoProgress,
            subtitle: "Live DropletHUDProgressHandle update"
        )
    }

    private func sampleFileURLs(matching utTypes: [String]) -> [URL] {
        let dir = session.environment.containerDirectory.appendingPathComponent("HarnessSamples", isDirectory: true)
        let filename: String
        if utTypes.contains(where: { $0.contains("image") || $0.contains("png") }) {
            filename = "sample-image.png"
        } else if utTypes.contains(where: { $0.contains("pdf") }) {
            filename = "sample-report.pdf"
        } else {
            filename = "sample-notes.txt"
        }
        return [dir.appendingPathComponent(filename)]
    }

    private func materializeSampleFiles(matching utTypes: [String]) -> [URL] {
        let urls = sampleFileURLs(matching: utTypes)
        guard let url = urls.first else { return [] }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data("DroppyKitHarness sample file".utf8).write(to: url)
        }
        return urls
    }

    private func runFileTrayAction(
        provider: any FileTrayActionProviding,
        action: DropletFileTrayAction,
        files: [URL]
    ) {
        fileTrayProgress = 0
        fileTrayStatus = "Running \(action.title)..."
        fileTrayOutcome = nil
        let context = DropletFileTrayActionContext(
            actionID: action.id,
            files: files,
            isFloatingTray: fileTrayIsFloating
        ) { fraction, status in
            fileTrayProgress = fraction
            if let status { fileTrayStatus = status }
        }
        Task { @MainActor in
            let outcome = await provider.performFileTrayAction(action.id, context: context)
            fileTrayProgress = nil
            fileTrayStatus = nil
            switch outcome {
            case .completed(let message):
                fileTrayOutcome = message ?? "Completed"
            case .replacedFiles(let urls, let message):
                fileTrayOutcome = message ?? "Replaced with \(urls.count) file(s)"
            case .appendedFiles(let urls, let message):
                fileTrayOutcome = message ?? "Appended \(urls.count) file(s)"
            case .copiedText(let text, let message):
                fileTrayOutcome = message ?? "Copied: \(text.prefix(24))"
            case .cancelled:
                fileTrayOutcome = "Cancelled"
            case .failed(let reason):
                fileTrayOutcome = "Failed: \(reason)"
            @unknown default:
                fileTrayOutcome = "Finished"
            }
        }
    }

    private func runTransformOperation(
        provider: any TransformActionProviding,
        operation: DropletTransformOperation
    ) {
        let inputs = materializeSampleFiles(matching: operation.supportedUTTypes)
        let outputDir = session.environment.containerDirectory.appendingPathComponent("HarnessTransformOut", isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        transformProgress = 0
        transformStatus = "Running \(operation.title)..."
        transformOutcome = nil

        Task { @MainActor in
            let result = await provider.performTransformOperation(
                operation.id,
                inputs: inputs,
                outputDirectory: outputDir
            ) { fraction, status in
                transformProgress = fraction
                if let status { transformStatus = status }
            }
            transformProgress = nil
            transformStatus = nil
            switch result {
            case .produced(let urls, let summary):
                transformOutcome = summary ?? "Produced \(urls.map(\.lastPathComponent).joined(separator: ", "))"
            case .noChange(let note):
                transformOutcome = note ?? "No change"
            case .cancelled:
                transformOutcome = "Cancelled"
            case .failed(let reason):
                transformOutcome = "Failed: \(reason)"
            @unknown default:
                transformOutcome = "Done"
            }
        }
    }

    private func describeClipboardOutcome(_ outcome: DropletClipboardActionOutcome) -> String {
        switch outcome {
        case .copy(let text): return "Copy: \(text.prefix(30))"
        case .paste(let text): return "Paste: \(text.prefix(30))"
        case .replaceEntry(let text): return "Replace: \(text.prefix(30))"
        case .toast(let message): return "Toast: \(message)"
        case .done: return "Done"
        case .failed(let reason): return "Failed: \(reason)"
        @unknown default: return "Completed"
        }
    }

    private static func chordKey(_ shortcut: DropletKeyboardShortcut) -> String {
        "\(shortcut.modifiers):\(shortcut.keyCode)"
    }

    private static func formatShortcut(_ shortcut: DropletKeyboardShortcut) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        var result = ""
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result + "Key(\(shortcut.keyCode))"
    }
}

// MARK: - Lock Screen Card Widget Stage (shared with Lock Screen page)

struct HarnessLockScreenWidgetStage: View {
    let provider: any LockScreenWidgetProviding
    let isDimmed: Bool

    var body: some View {
        HarnessStageFrame(caption: "Lock Screen card widgets · Compact and Card footprints on bright wallpaper") {
            VStack(spacing: DroppySpacing.lg) {
                ForEach(provider.lockScreenWidgets) { widget in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: widget.systemImage)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                            Text(verbatim: widget.title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.9))
                            Spacer(minLength: 0)
                            Text(verbatim: "Min refresh: \(Int(widget.minimumRefreshInterval))s")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.75))
                        }

                        HStack(alignment: .top, spacing: 14) {
                            ForEach(widget.supportedSizes, id: \.self) { size in
                                VStack(alignment: .leading, spacing: 6) {
                                    provider.makeLockScreenWidgetView(
                                        widget.id,
                                        context: DropletLockScreenWidgetContext(
                                            widgetID: widget.id,
                                            size: size,
                                            isDimmed: isDimmed,
                                            isPreview: true
                                        )
                                    )
                                    .frame(
                                        width: size == .compact ? 140 : 280,
                                        alignment: .topLeading
                                    )
                                    .padding(12)
                                    .background(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .fill(Color.black.opacity(isDimmed ? 0.35 : 0.45))
                                    )
                                    .environment(\.colorScheme, .dark)

                                    Text(verbatim: size == .compact ? "Compact" : "Card")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(
                    colors: [
                        Color(red: 0.25, green: 0.36, blue: 0.72),
                        Color(red: 0.14, green: 0.18, blue: 0.44)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
        }
    }
}
