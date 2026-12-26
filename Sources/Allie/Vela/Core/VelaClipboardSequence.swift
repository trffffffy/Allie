//
//  ThunderstormClipboardSequence.swift
//  Droppy
//
//  "Paste One by One": a hotkey that pastes the newest clipboard entry,
//  then the next older one on every press, without opening the launcher.
//  The order is fixed when a run starts, so the entries a paste brings back
//  to the top of the history do not come round again. A run starts over
//  after a minute without a press, and after it has pasted the oldest
//  entry. Each press shows "3 of 12" in the notch.
//
//  The hotkey is the "Paste One by One" command's, set on the Shortcuts
//  page like any other (`ThunderstormClipboardCommands`).
//

import AppKit
import DroppyKit
import SwiftUI

@MainActor
final class ThunderstormClipboardSequence {
    static let shared = ThunderstormClipboardSequence()

    /// A run ends after this long without a press.
    static let idleTimeout: TimeInterval = 60

    private var order: [UUID] = []
    private var position = 0
    private var lastPress: Date?

    private init() {}

    /// Pastes the next entry into the app in front.
    func pasteNext() {
        guard ClipboardManager.isFeatureEnabled else {
            ThunderstormStatus.failure(
                String(localized: "Clipboard history is off"),
                openSettings: {
                    AppDelegate.openVelaSettingsPage(pageID: ThunderstormSettingsPages.clipboard, title: "Clipboard")
                }
            )
            return
        }
        let manager = ClipboardManager.shared
        manager.bootstrapIfNeeded()

        let now = Date()
        let expired = lastPress.map { now.timeIntervalSince($0) > Self.idleTimeout } ?? true
        if expired || position >= order.count {
            startOver(from: manager.history)
        }
        lastPress = now

        // Skip deleted entries and entries that became private during the run.
        var next: ClipboardItem?
        while position < order.count, next == nil {
            let id = order[position]
            position += 1
            next = manager.history.first { $0.id == id && !$0.isConcealed }
        }
        guard let item = next else {
            order = []
            position = 0
            ThunderstormStatus.neutral(String(localized: "No more clips to paste"))
            return
        }

        manager.paste(item: item)
        presentHUD(index: position, count: order.count, title: ThunderstormClipboardSearch.title(for: item))
    }

    /// Starts a run over: the newest entry first, by the time it was copied.
    private func startOver(from history: [ClipboardItem]) {
        order = history
            .filter { !$0.isConcealed }
            .sorted { $0.date > $1.date }
            .map(\.id)
        position = 0
    }

    // MARK: - HUD

    private static let hudOwner = DropletID("droppy.thunderstorm.clipboard")
    private static let hudID = "paste-sequentially"

    private func presentHUD(index: Int, count: Int, title: String) {
        let counter = String(localized: "\(index) of \(count)")
        let displayID = DropletSurfaceDisplay.underCursor
        let request = DropletHUDRequest(
            id: Self.hudID,
            duration: 1.6,
            priority: .high,
            accessibilityLabel: String(localized: "Pasted \(counter)"),
            isExpanded: true,
            expandedContentHeight: ThunderstormClipboardSequenceCard.contentHeight,
            content: { ThunderstormClipboardSequenceStrip(counter: counter) },
            expanded: { ThunderstormClipboardSequenceCard(counter: counter, title: title) }
        )
        let shownInNotch = !DroppyState.shared.isExpanded(for: displayID)
            && DropletHUDPresenter.shared.present(request, from: Self.hudOwner, on: displayID)
        if !shownInNotch {
            ThunderstormExtensionFeedback.showHUD(String(localized: "Pasted \(counter)"))
        }
    }
}

// MARK: - In the notch

private struct ThunderstormClipboardSequenceStrip: View {
    let counter: String

    var body: some View {
        HStack {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.85))
            Spacer(minLength: 4)
            Text(verbatim: counter)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.85))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ThunderstormClipboardSequenceCard: View {
    static let contentHeight: CGFloat = 40

    let counter: String
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.85))
            Text(verbatim: title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.85))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(verbatim: counter)
                .font(.system(size: 13, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DroppySurfaceTokens.shelfInk)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
