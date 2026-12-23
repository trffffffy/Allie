//
//  ThunderstormMeetingNotch.swift
//  Droppy
//
//  The next meeting at a glance, in the notch: as a meeting's join card
//  appears in the launcher (the lead time before it starts), a short card
//  in the notch says what is next and when, so it is seen without opening
//  the launcher. "Icon" keeps the title out of sight (sharing a screen),
//  "Title" names the meeting.
//
//  It goes through the host's HUD slot (`DropletHUDPresenter`), so it waits
//  its turn behind every HUD of Droppy's own and never takes the notch from
//  something already on it, the way the Agents usage card does. Drawn once
//  per announcement with the countdown it had then; nothing redraws per
//  frame.
//
//  Kept small on purpose: a lasting next-meeting live activity with the
//  day's agenda on click would be a new activity kind in the notch view
//  itself. Until then the agenda is "Show Today's Meetings" in the launcher.
//

import AppKit
import DroppyKit
import SwiftUI

@MainActor
enum ThunderstormMeetingNotch {
    /// The slot's owner. Built in, so no droplet can collide with it.
    static let ownerID = DropletID("droppy.thunderstorm.meetings")
    private static var pending: ThunderstormMeeting?
    private static var waitTask: Task<Void, Never>?
    private static var sequence = 0

    /// Shows the card for `meeting` on a free notch, waiting up to a minute
    /// for one, and never once the meeting has started.
    static func announce(_ meeting: ThunderstormMeeting) {
        pending = meeting
        guard waitTask == nil else { return }
        waitTask = Task { @MainActor in
            let started = Date.now
            while let next = pending {
                guard !Task.isCancelled,
                      let current = currentAnnouncement(next),
                      Date.now.timeIntervalSince(started) <= 60 else {
                    pending = nil
                    break
                }
                if isNotchFree {
                    pending = nil
                    show(current)
                    break
                }
                do { try await Task.sleep(for: .seconds(1)) }
                catch {
                    pending = nil
                    break
                }
            }
            waitTask = nil
        }
    }

    private static func currentAnnouncement(_ meeting: ThunderstormMeeting) -> ThunderstormMeeting? {
        let now = Date.now
        guard ThunderstormMeetings.shared.isActive,
              ThunderstormMeetingsSettings.notchStyle != .off,
              let current = ThunderstormMeetings.shared.meeting(forKey: meeting.key),
              current.start > now,
              current.isInJoinWindow(at: now, lead: ThunderstormMeetingsSettings.leadTime) else { return nil }
        return current
    }

    /// Nothing on the notch the card would open over: no HUD showing or
    /// closing, and the shelf collapsed there.
    private static var isNotchFree: Bool {
        let manager = HUDManager.shared
        guard manager.activePresentationSignature == nil,
              manager.outgoingClosingPresentationSignature == nil else { return false }
        return !DroppyState.shared.isExpanded(for: DropletSurfaceDisplay.underCursor)
    }

    private static func show(_ meeting: ThunderstormMeeting) {
        guard let meeting = currentAnnouncement(meeting) else { return }
        let style = ThunderstormMeetingsSettings.notchStyle
        guard style != .off else { return }
        let displayID = DropletSurfaceDisplay.underCursor
        let minutes = max(1, Int((meeting.start.timeIntervalSinceNow / 60).rounded(.up)))
        let countdown = String(localized: "\(minutes) min")
        let time = ThunderstormMeetingRow.timeRange(start: meeting.start, end: meeting.end)
        let title = style == .title ? meeting.title : String(localized: "Next meeting")
        let color = meeting.colorHex.flatMap { NSColor(hex: $0) }.map(Color.init(nsColor:)) ?? Color.accentColor
        let symbol = meeting.hasLink ? "video.fill" : "calendar"
        sequence += 1
        let request = DropletHUDRequest(
            id: "next-meeting-\(sequence)",
            duration: 6,
            priority: .normal,
            accessibilityLabel: title + ", " + countdown + ", " + time,
            isExpanded: true,
            expandedContentHeight: ThunderstormMeetingNotchCard.contentHeight,
            content: {
                ThunderstormMeetingNotchStrip(symbol: symbol, color: color, countdown: countdown)
            },
            expanded: {
                ThunderstormMeetingNotchCard(
                    symbol: symbol,
                    color: color,
                    title: title,
                    detail: countdown + " · " + time
                )
            }
        )
        _ = DropletHUDPresenter.shared.present(request, from: ownerID, on: displayID)
    }
}

private struct ThunderstormMeetingNotchStrip: View {
    let symbol: String
    let color: Color
    let countdown: String

    var body: some View {
        HStack {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
            Spacer(minLength: 4)
            Text(verbatim: countdown)
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.85))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ThunderstormMeetingNotchCard: View {
    static let contentHeight: CGFloat = 48

    let symbol: String
    let color: Color
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color)
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DroppySurfaceTokens.shelfInk)
                    .lineLimit(1)
                Text(verbatim: detail)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DroppySurfaceTokens.shelfInk.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}
