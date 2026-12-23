//
//  ThunderstormStatus.swift
//  Droppy
//
//  The pill that confirms an action with nothing else to show for itself:
//
//  - a check mark when something changed ("Path copied"),
//  - a neutral dot when there was nothing to do ("Trash is already empty"),
//  - a red mark and a short reason when it failed, with "Open Settings"
//    when a permission is what is missing.
//
//  While the launcher is up the pill sits in its footer. Once the launcher
//  has closed (the action ran on the app behind it, or took a while), the
//  same message goes to Droppy's notch, where it is seen after the panel is
//  gone.
//

import AppKit
import DroppyKit
import SwiftUI

struct ThunderstormStatusMessage: Identifiable, Equatable {
    enum Kind: Equatable {
        /// Something changed.
        case success
        /// There was nothing to do.
        case neutral
        /// It failed; the title says why.
        case failure
    }

    let id: UUID
    let kind: Kind
    let title: String
    /// A button in the pill ("Undo", "Open Settings").
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
    /// A symbol of the message's own in place of the kind's mark.
    var customSymbolName: String?

    init(
        id: UUID = UUID(),
        kind: Kind,
        title: String,
        actionTitle: String? = nil,
        action: (@MainActor () -> Void)? = nil,
        customSymbolName: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.actionTitle = actionTitle
        self.action = action
        self.customSymbolName = customSymbolName
    }

    static func == (lhs: ThunderstormStatusMessage, rhs: ThunderstormStatusMessage) -> Bool {
        lhs.id == rhs.id
    }

    /// How long it stays: a failure, or a pill with a button, longer.
    var duration: TimeInterval {
        if kind == .failure || action != nil { return 4 }
        return 2.2
    }

    var symbolName: String {
        if let customSymbolName { return customSymbolName }
        switch kind {
        case .success: return "checkmark.circle.fill"
        case .neutral: return "circle.fill"
        case .failure: return "xmark.circle.fill"
        }
    }

    var tint: Color {
        switch kind {
        case .success: return .green
        case .neutral: return ThunderstormStyle.Ink.tertiary
        case .failure: return .red
        }
    }
}

@MainActor
enum ThunderstormStatus {
    static func success(_ title: String, actionTitle: String? = nil, action: (@MainActor () -> Void)? = nil) {
        show(ThunderstormStatusMessage(kind: .success, title: title, actionTitle: actionTitle, action: action))
    }

    static func neutral(_ title: String) {
        show(ThunderstormStatusMessage(kind: .neutral, title: title))
    }

    /// `openSettings` names where the missing permission is granted; the
    /// pill then offers "Open Settings".
    static func failure(_ title: String, openSettings: (@MainActor () -> Void)? = nil) {
        show(ThunderstormStatusMessage(
            kind: .failure,
            title: title,
            actionTitle: openSettings == nil ? nil : String(localized: "Open Settings"),
            action: openSettings
        ))
        HapticFeedback.error()
    }

    /// In the launcher while it is up, in the notch once it is not.
    static func show(_ message: ThunderstormStatusMessage) {
        let controller = ThunderstormWindowController.shared
        if controller.isVisible, !controller.isClosing {
            controller.palette.post(message)
            // The pill is silent otherwise; the notch path carries its words
            // in its HUD request.
            ThunderstormAccessibility.announce(message.title)
        } else {
            showInNotch(message)
        }
    }

    /// For a result that arrives after the launcher closed, or a long job
    /// whose end the user should see wherever they are.
    static func showInNotch(_ message: ThunderstormStatusMessage) {
        let displayID = DropletSurfaceDisplay.underCursor
        // Only the kind and the words cross into the notch: the message's
        // button belongs to the launcher.
        let kind = message.kind
        let title = message.title
        let request = DropletHUDRequest(
            id: "status-\(message.id.uuidString)",
            duration: message.duration,
            priority: kind == .failure ? .high : .normal,
            accessibilityLabel: title,
            isExpanded: true,
            expandedContentHeight: ThunderstormStatusNotchCard.contentHeight,
            content: { ThunderstormStatusNotchStrip(kind: kind) },
            expanded: { ThunderstormStatusNotchCard(kind: kind, title: title) }
        )
        let shownInNotch = !DroppyState.shared.isExpanded(for: displayID)
            && DropletHUDPresenter.shared.present(request, from: notchOwner, on: displayID)
        if !shownInNotch {
            // The shelf holds the notch: the line near the bottom of the
            // screen extensions use.
            ThunderstormExtensionFeedback.showHUD(message.title)
        }
    }

    private static let notchOwner = DropletID("droppy.thunderstorm.status")
}

// MARK: - VoiceOver

/// What the launcher says out loud while VoiceOver runs: a highlighted row
/// the arrow keys moved to, a status pill. An extension of the Accessibility
/// reads' own type (`ThunderstormPlaceholders.swift`), which is main-actor.
@MainActor
extension ThunderstormAccessibility {
    static func announce(_ message: String) {
        guard NSWorkspace.shared.isVoiceOverEnabled, !message.isEmpty else { return }
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue,
            ]
        )
    }
}

// MARK: - The pill

struct ThunderstormStatusPill: View {
    let message: ThunderstormStatusMessage
    /// True where the pill is given a width it has to keep within (the
    /// footer, `ThunderstormFooterLayout`): its message then truncates
    /// instead of running over the controls beside it. Its button never
    /// does. False, the pill is always as wide as what it says.
    var fitsOfferedWidth = false
    let onAction: () -> Void

    private typealias Style = ThunderstormStyle

    var body: some View {
        let pill = HStack(spacing: Style.Gap.snug) {
            Image(systemName: message.symbolName)
                .font(.system(size: message.kind == .neutral && message.customSymbolName == nil ? Style.scaled(6) : Style.scaled(13), weight: .semibold))
                .foregroundStyle(message.customSymbolName == nil ? message.tint : Style.Ink.secondary)
                .frame(width: Style.scaled(14))
            Text(verbatim: message.title)
                .font(Style.Fonts.footer)
                .foregroundStyle(Style.Ink.primary)
                .lineLimit(1)
            if let actionTitle = message.actionTitle {
                Button(action: onAction) {
                    Text(verbatim: actionTitle)
                        .font(Style.Fonts.footer)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .layoutPriority(1)
            }
        }
        .padding(.horizontal, Style.Gap.loose)
        .frame(height: Style.Metric.statusPillHeight)
        .thunderstormFrostedGlass(in: Capsule())

        Group {
            if fitsOfferedWidth {
                pill.fixedSize(horizontal: false, vertical: true)
            } else {
                pill.fixedSize()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - In the notch

private struct ThunderstormStatusNotchStrip: View {
    let kind: ThunderstormStatusMessage.Kind

    var body: some View {
        HStack {
            Image(systemName: "bolt.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.85))
            Spacer(minLength: 4)
            Image(systemName: ThunderstormStatusMessage(kind: kind, title: "").symbolName)
                .font(.system(size: kind == .neutral ? 7 : 14, weight: .semibold))
                .foregroundStyle(ThunderstormStatusMessage(kind: kind, title: "").tint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ThunderstormStatusNotchCard: View {
    static let contentHeight: CGFloat = 40

    let kind: ThunderstormStatusMessage.Kind
    let title: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: ThunderstormStatusMessage(kind: kind, title: "").symbolName)
                .font(.system(size: kind == .neutral ? 8 : 18, weight: .semibold))
                .foregroundStyle(ThunderstormStatusMessage(kind: kind, title: "").tint)
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DroppySurfaceTokens.shelfInk)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
